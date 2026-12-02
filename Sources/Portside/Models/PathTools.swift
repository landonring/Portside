import Foundation

enum PathTools {
    /// `/var/...` and `/private/var/...` (and any symlinked home) name the same
    /// folder. The kernel reports a process working directory in its resolved
    /// form, so paths must be compared after resolution or a running project
    /// looks like a different folder from the one that was discovered.
    static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}
