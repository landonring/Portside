import Foundation

/// Finds startable projects by walking a small set of likely roots.
///
/// The walk is bounded by depth, directory count and a wall-clock budget so a
/// large home folder can never stall the app. Anything hidden or obviously
/// build output is pruned before it is descended into.
///
/// A Git repository found while walking is treated as one project: its root is
/// the unit, whether or not Portside can name a command for it. Descending into
/// a repository is how a whole app ends up represented by one worker package
/// inside it. A scan root is a container the caller chose to search — `$HOME`
/// can itself be a dotfiles repository — so it is always walked into.
enum ProjectScanner {
    struct Root {
        let path: String
        let depth: Int
    }

    private static let prunedNames: Set<String> = [
        "node_modules", "Library", "Applications", "Pods", "vendor",
        "dist", "build", "target", ".next", "out", "coverage",
        "__pycache__", "venv", ".venv", "env", "tmp", "logs"
    ]

    private static let prunedSuffixes = [".app", ".framework", ".bundle", ".photoslibrary"]

    private static let maximumDirectories = 4_000
    private static let timeBudget: TimeInterval = 3.0

    /// Roots worth checking on a typical Mac, with a shallower depth for the
    /// home folder so the walk stays cheap.
    static func defaultRoots(home: String = NSHomeDirectory()) -> [Root] {
        let named = [
            "Desktop/Projects", "Desktop", "Documents", "Downloads",
            "Developer", "Projects", "Code", "code", "dev", "src", "work", "repos"
        ]

        var roots: [Root] = named.map { Root(path: "\(home)/\($0)", depth: 4) }
        roots.append(Root(path: home, depth: 3))
        return roots
    }

    static func roots(from paths: [String]) -> [Root] {
        paths.map { Root(path: $0, depth: 4) }
    }

    static func scan(_ roots: [Root]) -> [RunnableProject] {
        let fileManager = FileManager.default
        let deadline = Date().addingTimeInterval(timeBudget)

        var visited: Set<String> = []
        var discovered: [RunnableProject] = []
        var walkedPerRoot: [Int: Int] = [:]
        var stack: [(path: String, depth: Int, limit: Int, root: Int)] = []

        // Each root carries its own depth allowance, inherited by its children.
        // Most specific roots are pushed last so the LIFO stack pops them first:
        // otherwise the shallow `$HOME` root reaches a folder at its own limit
        // first, and `visited` makes the deeper named root skip it entirely.
        let ordered = roots.sorted {
            $0.path.components(separatedBy: "/").count
                < $1.path.components(separatedBy: "/").count
        }
        let usable = ordered.filter { isUsable($0.path, fileManager: fileManager) }
        // Each root gets its own share of the budget. A single cap shared by every
        // root let one large folder end the whole walk, so a project in every
        // folder after it silently never appeared.
        let perRootBudget = max(200, maximumDirectories / max(1, usable.count))

        for (index, root) in usable.enumerated() {
            stack.append((root.path, 0, root.depth, index))
        }

        while let entry = stack.popLast() {
            if Date() > deadline { break }

            let walked = walkedPerRoot[entry.root, default: 0]
            guard walked < perRootBudget else { continue }
            walkedPerRoot[entry.root] = walked + 1

            // Lowercased because macOS is case-insensitive by default, so `~/Code`
            // and `~/code` are one folder and would otherwise be walked, and
            // listed, twice.
            let resolved = PathTools.canonical(entry.path).lowercased()
            guard visited.insert(resolved).inserted else { continue }

            if let project = makeProject(at: entry.path, fileManager: fileManager) {
                discovered.append(project)
                // A project root is not descended into further: nested packages
                // are usually workspaces rather than separate services.
                continue
            }

            // No command here, but this is still a repository root found while
            // walking. Going in would offer its internal packages (`Repo/cf`,
            // `Repo/desktop`) as if one of them were the app. A scan root is a
            // container, not a project: `$HOME` may be a dotfiles repository,
            // and stopping there would hide everything beneath it.
            if entry.depth > 0, ProjectResolver.isRepositoryRoot(at: entry.path) {
                continue
            }

            guard entry.depth < entry.limit else { continue }

            guard let children = try? fileManager.contentsOfDirectory(atPath: entry.path) else { continue }
            for child in children {
                if shouldPrune(child) { continue }
                let childPath = (entry.path as NSString).appendingPathComponent(child)
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: childPath, isDirectory: &isDirectory),
                      isDirectory.boolValue else { continue }
                stack.append((childPath, entry.depth + 1, entry.limit, entry.root))
            }
        }

        return discovered.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - Detection

    /// Returns a project only when there is a command we are confident about.
    private static func makeProject(at directory: String, fileManager: FileManager) -> RunnableProject? {
        // Reuse the same manifest walk the running list uses, but only accept a
        // hit that belongs to this exact folder.
        guard let resolved = ProjectResolver.shared.project(forWorkingDirectory: directory),
              resolved.path == directory else {
            return nil
        }

        guard let plan = command(for: directory, fileManager: fileManager) else {
            return nil
        }

        return RunnableProject(
            path: directory,
            name: resolved.name,
            kind: resolved.kind,
            command: plan.command,
            script: plan.script
        )
    }

    private static func command(
        for directory: String,
        fileManager: FileManager
    ) -> (command: String, script: String?)? {
        func exists(_ name: String) -> Bool {
            fileManager.fileExists(atPath: (directory as NSString).appendingPathComponent(name))
        }

        // Node: borrow the project's own script rather than inventing one.
        if exists("package.json"), let node = nodeCommand(in: directory, fileManager: fileManager) {
            return node
        }

        if exists("manage.py") {
            return ("python3 manage.py runserver", nil)
        }

        if exists("bin/rails") {
            return ("bin/rails server", nil)
        }

        if exists("go.mod") {
            return ("go run .", nil)
        }

        if exists("Cargo.toml") {
            return ("cargo run", nil)
        }

        // A repository can name its own entry point without a package manifest,
        // the way Skyward's README says `./start.sh`.
        if let launcher = launcher(in: directory, fileManager: fileManager) {
            return (launcher, nil)
        }

        return nil
    }

    /// The conventional run script at a project root. Only an executable file
    /// counts: an exec bit lost when a folder was zipped is not guessed at.
    private static func launcher(in directory: String, fileManager: FileManager) -> String? {
        for name in ["run.sh", "start.sh", "dev.sh", "serve.sh"] {
            let path = (directory as NSString).appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
                  !isDirectory.boolValue,
                  fileManager.isExecutableFile(atPath: path) else { continue }
            return "./" + name
        }
        return nil
    }

    private static func nodeCommand(
        in directory: String,
        fileManager: FileManager
    ) -> (command: String, script: String?)? {
        let manifest = (directory as NSString).appendingPathComponent("package.json")
        guard let data = fileManager.contents(atPath: manifest),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = object["scripts"] as? [String: Any] else {
            return nil
        }

        let preferred = ["dev", "start", "serve", "develop", "watch"]
        guard let script = preferred.first(where: { scripts[$0] != nil }) else { return nil }

        func exists(_ name: String) -> Bool {
            fileManager.fileExists(atPath: (directory as NSString).appendingPathComponent(name))
        }

        // The lock file says how the project was installed, not that this Mac
        // can still run that tool. A `bun.lock` next to a missing bun produced
        // "bun: command not found" on a project that npm runs perfectly well,
        // so a manager is only chosen when its binary is actually installed.
        let managers: [(lock: [String], tool: String, command: String)] = [
            (["bun.lockb", "bun.lock"], "bun", "bun run"),
            (["pnpm-lock.yaml"], "pnpm", "pnpm run"),
            (["yarn.lock"], "yarn", "yarn"),
            ([], "npm", "npm run")
        ]

        let installed = managers.filter { ShellEnvironment.locate($0.tool) != nil }
        let fromLock = managers.first { manager in manager.lock.contains(where: exists) }

        let runner: String
        if let fromLock {
            if installed.contains(where: { $0.tool == fromLock.tool }) {
                runner = fromLock.command
            } else if let npm = installed.first(where: { $0.tool == "npm" }) {
                // Node is present by definition (there is a package.json script
                // to run), and npm always ships with it.
                runner = npm.command
            } else {
                runner = fromLock.command
            }
        } else {
            runner = installed.first(where: { $0.tool == "npm" })?.command ?? "npm run"
        }

        return ("\(runner) \(script)", script)
    }

    // MARK: - Walking helpers

    private static func shouldPrune(_ name: String) -> Bool {
        if name.hasPrefix(".") { return true }
        if prunedNames.contains(name) { return true }
        return prunedSuffixes.contains { name.hasSuffix($0) }
    }

    private static func isUsable(_ path: String, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
