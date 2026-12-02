import Foundation
import NodeSupport

/// Headless modes used to verify behaviour without launching the UI.
///
///   Portside --scan [--all] [--json]      every listening service
///   Portside --projects [--root PATH]… [--json]
///   Portside --node-plan PATH             what Node a folder needs
///   Portside --node-install RANGE         install a managed Node
///   Portside --node-env PATH              the command a start would run
enum CLI {
    static func handleIfRequested() {
        let arguments = CommandLine.arguments

        if let index = arguments.firstIndex(of: "--node-plan"), index + 1 < arguments.count {
            runNodePlan(path: arguments[index + 1])
        }

        if let index = arguments.firstIndex(of: "--node-env"), index + 1 < arguments.count {
            runNodeEnvironment(path: arguments[index + 1], arguments: arguments)
        }

        if let index = arguments.firstIndex(of: "--node-install"), index + 1 < arguments.count {
            runNodeInstall(specification: arguments[index + 1])
        }

        if arguments.contains("--scan") {
            runScan(arguments)
        }

        if arguments.contains("--projects") {
            runProjects(arguments)
        }
    }

    // MARK: - Node

    /// Prints the requirement a folder declares and how it would be satisfied.
    private static func runNodePlan(path: String) -> Never {
        let directory = (path as NSString).expandingTildeInPath
        print("folder       \(directory)")

        // The app only considers Node requirements for a folder that is a Node
        // project; the CLI says so rather than resolving one it would ignore.
        let manifest = FileManager.default.fileExists(
            atPath: (directory as NSString).appendingPathComponent("package.json")
        )
        print("manifest     \(manifest ? "package.json" : "none (Portside would not install a Node)")")

        let detected = NodeRequirement.detect(in: directory)
        if let detected {
            print("requirement  \(detected.raw)  (\(detected.source.label))")
        } else {
            print("requirement  none declared")
        }

        let system = NodeManager.detectSystemNode()
        print("system node  \(system ?? "not found")")

        let managed = NodeInstaller.installedRuntimes()
        print("managed      \(managed.isEmpty ? "none" : managed.map(\.displayVersion).joined(separator: ", "))")

        guard manifest, let requirement = detected else { exit(0) }

        switch NodeResolver.choose(
            requirement: requirement.range,
            requiresNode: true,
            assigned: nil,
            installed: managed,
            system: system.flatMap(SemanticVersion.init)
        ) {
        case .runtime(let runtime):
            print("resolution   managed \(runtime.displayVersion)")
            exit(0)
        case .system:
            print("resolution   system \(system ?? "none")")
            exit(0)
        case .install:
            break
        }

        print("resolution   needs an install")
        switch block({ try await NodeCatalog.releases() }) {
        case .success(let releases):
            if let release = NodeCatalog.choose(from: releases, matching: requirement.range) {
                let flavor = release.lts.map { "LTS \($0)" } ?? "Current"
                print("target       \(release.displayVersion)  (\(flavor), darwin-\(NodeCatalog.architecture))")
                print("archive      \(release.archiveURL(NodeCatalog.architecture).absoluteString)")
            } else {
                print("target       no published release matches")
            }
        case .failure(let error):
            print("target       could not read the release list: \(error.localizedDescription)")
        }
        exit(0)
    }

    /// Installs a managed runtime, with the same steps the sheet runs.
    private static func runNodeInstall(specification: String) -> Never {
        guard let range = VersionRange(specification) else {
            FileHandle.standardError.write(Data("could not parse range: \(specification)\n".utf8))
            exit(2)
        }

        switch block({ try await NodeCatalog.releases() }) {
        case .failure(let error):
            FileHandle.standardError.write(Data("release list failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        case .success(let releases):
            guard let release = NodeCatalog.choose(from: releases, matching: range) else {
                FileHandle.standardError.write(Data("no release matches \(specification)\n".utf8))
                exit(1)
            }

            print("installing \(release.displayVersion) (darwin-\(NodeCatalog.architecture))")

            let bucket = ProgressBucket()
            let result = block {
                try await NodeInstaller.install(release) { phase in
                    switch phase {
                    case .downloading(let received, let total):
                        guard total > 0 else { return }
                        let percent = Int(Double(received) / Double(total) * 100)
                        if bucket.value != percent / 10 {
                            bucket.value = percent / 10
                            print("  download \(percent)%")
                        }
                    case .verifying:
                        print("  verifying sha256")
                    case .installing:
                        print("  unpacking")
                    }
                }
            }

            switch result {
            case .success(let runtime):
                let reported = (try? NodeInstaller.versionString(of: runtime)) ?? "?"
                print("installed    \(runtime.directory.path)")
                print("node --version → \(reported.trimmingCharacters(in: .whitespacesAndNewlines))")
                exit(0)
            case .failure(let error):
                FileHandle.standardError.write(Data("install failed: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
    }

    /// Prints the exact bash command ServerRunner would use for a folder.
    private static func runNodeEnvironment(path: String, arguments: [String]) -> Never {
        let directory = (path as NSString).expandingTildeInPath

        var command = "npm run dev"
        if let index = arguments.firstIndex(of: "--command"), index + 1 < arguments.count {
            command = arguments[index + 1]
        }

        var bin: String?
        var source = "system"

        let manifest = FileManager.default.fileExists(
            atPath: (directory as NSString).appendingPathComponent("package.json")
        )
        let requirement = manifest ? NodeRequirement.detect(in: directory) : nil
        let installed = NodeInstaller.installedRuntimes()
        let system = NodeManager.detectSystemNode()

        switch NodeResolver.choose(
            requirement: requirement?.range,
            requiresNode: manifest,
            assigned: nil,
            installed: installed,
            system: system.flatMap(SemanticVersion.init)
        ) {
        case .runtime(let runtime):
            bin = runtime.binDirectory
            source = "managed \(runtime.displayVersion)"
        case .system:
            source = system.map { "system \($0)" } ?? "system (none installed)"
        case .install:
            source = "needs an install" + (requirement.map { " of \($0.raw)" } ?? "")
        }

        print("node         \(source)")
        print("command      \(NodeShell.command(command, binDirectory: bin))")
        exit(0)
    }

    /// Bridges an async operation into the synchronous CLI startup.
    private static func block<T>(_ operation: @escaping () async throws -> T) -> Result<T, Error> {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<T>()

        Task {
            do {
                box.value = .success(try await operation())
            } catch {
                box.value = .failure(error)
            }
            semaphore.signal()
        }

        semaphore.wait()
        return box.value ?? .failure(NodeInstallError.download("The operation never finished."))
    }

    private final class ResultBox<T>: @unchecked Sendable {
        var value: Result<T, Error>?
    }

    private final class ProgressBucket: @unchecked Sendable {
        var value = -1
    }

    // MARK: - Scan

    private static func runScan(_ arguments: [String]) -> Never {
        let includeSystem = arguments.contains("--all")
        let asJSON = arguments.contains("--json")

        var services = ScannerEngine.scan(showSystem: includeSystem)
        for index in services.indices {
            services[index].health = TCPProbe.status(
                host: services[index].probeHost,
                port: services[index].port
            ).health
        }
        services = Service.sortedByPort(services)

        if asJSON {
            printJSON(services)
        } else {
            printTable(services)
        }

        exit(0)
    }


    // MARK: - Projects

    private static func runProjects(_ arguments: [String]) -> Never {
        let asJSON = arguments.contains("--json")

        var roots: [String] = []
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--root", index + 1 < arguments.count {
                roots.append(arguments[index + 1])
                index += 2
                continue
            }
            index += 1
        }

        let scanRoots = roots.isEmpty
            ? ProjectScanner.defaultRoots()
            : ProjectScanner.roots(from: roots)

        let projects = ProjectScanner.scan(scanRoots)

        if asJSON {
            let payload: [[String: Any]] = projects.map { project in
                [
                    "name": project.name,
                    "path": project.path,
                    "kind": project.kind.rawValue,
                    "command": project.command,
                    "script": project.script ?? ""
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            } else {
                print("[]")
            }
            exit(0)
        }

        guard !projects.isEmpty else {
            print("No startable projects found in \(scanRoots.count) root(s).")
            exit(0)
        }

        let headers = ["PROJECT", "KIND", "COMMAND", "PATH"]
        let rows: [[String]] = projects.map {
            [$0.name, $0.kind.label, $0.command, $0.displayPath]
        }

        let widths = (0..<headers.count).map { column in
            max(headers[column].count, rows.map { $0[column].count }.max() ?? 0)
        }

        func line(_ cells: [String]) -> String {
            cells.enumerated().map { column, cell in
                cell.padding(toLength: widths[column], withPad: " ", startingAt: 0)
            }.joined(separator: "  ")
        }

        print(line(headers))
        print(widths.map { String(repeating: "-", count: $0) }.joined(separator: "  "))
        for row in rows { print(line(row)) }
        print("")
        print("\(projects.count) startable project\(projects.count == 1 ? "" : "s")")
        exit(0)
    }

    // MARK: - Output

    private static func printTable(_ services: [Service]) {
        guard !services.isEmpty else {
            print("No listening services found.")
            return
        }

        let headers = ["PROJECT", "KIND", "PORT", "PID", "MEMORY", "UPTIME", "HEALTH", "DIRECTORY"]
        var rows: [[String]] = []

        for service in services {
            rows.append([
                service.project?.name ?? service.processName,
                service.kindLabel,
                String(service.port),
                String(service.pid),
                service.memoryText,
                service.uptimeText,
                service.health.rawValue,
                service.project?.displayPath ?? service.cwd
            ])
        }

        let widths = (0..<headers.count).map { column in
            max(headers[column].count, rows.map { $0[column].count }.max() ?? 0)
        }

        func line(_ cells: [String]) -> String {
            cells.enumerated().map { column, cell in
                cell.padding(toLength: widths[column], withPad: " ", startingAt: 0)
            }.joined(separator: "  ")
        }

        print(line(headers))
        print(widths.map { String(repeating: "-", count: $0) }.joined(separator: "  "))
        for row in rows { print(line(row)) }
        print("")
        print("\(services.count) listening service\(services.count == 1 ? "" : "s")")
    }

    private static func printJSON(_ services: [Service]) {
        let payload: [[String: Any]] = services.map { service in
            var entry: [String: Any] = [
                "pid": Int(service.pid),
                "port": Int(service.port),
                "address": service.address,
                "family": service.family,
                "process": service.processName,
                "executable": service.exePath,
                "cwd": service.cwd,
                "memoryBytes": service.memoryBytes,
                "startedAt": ISO8601DateFormatter().string(from: service.startDate),
                "health": service.health.rawValue
            ]
            if let project = service.project {
                entry["project"] = project.name
                entry["projectPath"] = project.path
                entry["projectKind"] = project.kind.rawValue
            }
            return entry
        }

        guard
            let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
            let text = String(data: data, encoding: .utf8)
        else {
            print("[]")
            return
        }
        print(text)
    }
}
