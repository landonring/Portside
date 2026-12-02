import Foundation
import AppKit

/// Opening URLs, honouring the user's chosen browser.
enum URLOpener {
    static func open(_ url: URL, preferredBrowserPath: String) {
        let trimmed = preferredBrowserPath.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) {
            let applicationURL = URL(fileURLWithPath: trimmed)
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: applicationURL, configuration: configuration) { _, _ in }
            return
        }

        NSWorkspace.shared.open(url)
    }
}
