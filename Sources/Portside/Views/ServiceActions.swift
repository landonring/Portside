import SwiftUI

/// Working with URLs on the current selection, shared by the detail pane and menus.
struct ServiceActions {
    static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func revealInFinder(_ service: Service) {
        reveal(path: service.project?.path ?? service.cwd)
    }

    static func reveal(path: String) {
        guard !path.isEmpty else { return }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
