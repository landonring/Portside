import SwiftUI
import AppKit

/// Marks the window it is installed in as borderless.
///
/// Both the main window and the Settings pane use it; alerts and panels keep
/// their normal chrome. The work happens once, when the view enters a window —
/// a plain representable re-applied it on every SwiftUI update, which meant
/// rewriting the window's style several times a second.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowChromeView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowChromeView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        AppWindowStyler.apply(to: window)
    }
}

enum AppWindowStyler {
    static func apply(to window: NSWindow) {
        guard window.styleMask.contains(.titled) else { return }

        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        // With no bar to grab, the window moves by its surface.
        window.isMovableByWindowBackground = true
    }
}
