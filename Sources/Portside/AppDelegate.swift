import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Portside is a utility: closing the window should end the process rather
    /// than leave an invisible app running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }
}
