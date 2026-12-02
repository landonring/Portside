import Foundation

/// A folder on disk that Portside knows how to start.
///
/// Discovery is deliberately conservative: a project is only listed if there is
/// a command we are confident about, so the Start button never guesses wrong.
struct RunnableProject: Identifiable, Hashable {
    let path: String
    let name: String
    let kind: ProjectKind
    /// Human-readable command, shown in the UI.
    let command: String
    /// The npm-style script name, when the command came from package.json.
    let script: String?
    /// Resolved once at discovery. The sidebar compares this against running
    /// processes on every redraw, so it must not cost a syscall per row per frame.
    let canonicalPath: String

    var id: String { path }

    init(path: String, name: String, kind: ProjectKind, command: String, script: String?) {
        self.path = path
        self.name = name
        self.kind = kind
        self.command = command
        self.script = script
        self.canonicalPath = PathTools.canonical(path)
    }

    var displayPath: String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    var subtitle: String {
        if let script {
            return "\(kind.label) · \(script)"
        }
        return kind.label
    }
}
