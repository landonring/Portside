import Foundation

/// Builds the shell command a project is started with, optionally in front of a
/// Portside-managed Node.
public enum NodeShell {
    /// Prefixes the command with a PATH export.
    ///
    /// The export happens *inside* the login shell, after the user's profiles
    /// have run: putting the directory in the process environment alone would
    /// let a profile's own `node` (nvm, Homebrew) win, and the project would run
    /// on the version we were trying to replace.
    public static func command(_ command: String, binDirectory: String?) -> String {
        guard let binDirectory, !binDirectory.isEmpty else { return command }
        return "export PATH=\(quoted(binDirectory)):\"$PATH\"; \(command)"
    }

    public static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

}
