import Foundation

/// The environment a terminal would give a command.
///
/// An app opened from Finder starts with a bare
/// `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, so tools the user installed — bun,
/// pnpm, a node from nvm — are invisible even though they work in Terminal.
/// That is exactly how `bun run dev` exited 127 inside Portside while working
/// by hand. The login shell is asked for its PATH once, known developer
/// directories are merged in, and every child starts with the result.
enum ShellEnvironment {
    /// The user's login shell, falling back to zsh when `SHELL` is unset.
    static let shell: String = {
        let declared = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        if FileManager.default.isExecutableFile(atPath: declared) { return declared }
        return "/bin/zsh"
    }()

    /// The environment handed to every started server.
    static let variables: [String: String] = resolve()

    /// Directories installers use that a login shell may not export. Only the
    /// ones that exist are added, and nothing is prepended: the user's own
    /// ordering wins.
    private static let knownDirectories = [
        "~/.bun/bin",
        "~/.local/bin",
        "~/.npm-global/bin",
        "~/.cargo/bin",
        "~/.volta/bin",
        "~/.asdf/shims",
        "~/.local/share/mise/shims",
        "~/Library/pnpm",
        "/opt/homebrew/bin",
        "/opt/homebrew/sbin",
        "/usr/local/bin",
        "/usr/local/sbin"
    ]

    /// The absolute path of an executable on the resolved PATH, or nil when it
    /// is not installed. Used to keep discovery from offering a runner the Mac
    /// cannot actually run.
    static func locate(_ tool: String) -> String? {
        if tool.contains("/") {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: tool, isDirectory: &isDirectory),
                  !isDirectory.boolValue else { return nil }
            return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil
        }

        let path = variables["PATH"] ?? ""
        for directory in path.split(separator: ":") {
            let candidate = (String(directory) as NSString).appendingPathComponent(tool)
            // `isExecutableFile` also returns true for directories that carry a
            // search bit, so a folder named like the tool must be rejected
            // rather than offered as a command that cannot run.
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate, isDirectory: &isDirectory),
                  !isDirectory.boolValue,
                  FileManager.default.isExecutableFile(atPath: candidate) else { continue }
            return candidate
        }
        return nil
    }

    // MARK: - Resolution

    private static func resolve() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        var entries = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)

        if let shellPath = loginShellPath() {
            entries.append(contentsOf: shellPath.split(separator: ":").map(String.init))
        }

        let home = NSHomeDirectory()
        for directory in knownDirectories {
            let expanded = directory.hasPrefix("~/")
                ? home + directory.dropFirst(1)
                : directory
            if FileManager.default.fileExists(atPath: expanded) {
                entries.append(expanded)
            }
        }

        var seen = Set<String>()
        environment["PATH"] = entries
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ":")

        environment["SHELL"] = shell
        if environment["TERM"] == nil { environment["TERM"] = "xterm-256color" }
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        return environment
    }

    /// Asks the shell what a terminal's PATH looks like. Timed, because a broken
    /// profile must never hang the app, and silent, because it is a background
    /// detail the user never asked for.
    private static func loginShellPath() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        // `-i` sources the interactive rc file, which is where the bun, npm and
        // nvm installers write their PATH; `-l` also covers login profiles.
        process.arguments = ["-ilc", "printf '%s' \"$PATH\""]
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)
        // Profiles sometimes print a banner, so only the last line counts.
        let lastLine = text.split(separator: "\n").last.map(String.init) ?? text
        let candidate = lastLine.trimmingCharacters(in: .whitespacesAndNewlines)

        // Spaces are legal in a PATH (`~/Library/Application Support/...`), so
        // the shape check is that every entry is absolute, not that there are
        // no spaces — rejecting them quietly disabled this whole lookup.
        let entries = candidate.split(separator: ":", omittingEmptySubsequences: false)
        guard !entries.isEmpty, entries.allSatisfy({ $0.hasPrefix("/") }) else { return nil }
        return candidate
    }
}
