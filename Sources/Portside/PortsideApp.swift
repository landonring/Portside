import SwiftUI

/// Project links used by the About and Help menus.
enum AppLinks {
    static let repository = URL(string: "https://github.com/landonring/Portside")!
    static let releases = URL(string: "https://github.com/landonring/Portside/releases/latest")!
}

/// The Settings window, opened by id so the gear and ⌘, always work.
enum SettingsWindow {
    static let identifier = "settings"
}

struct SettingsCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openWindow(id: SettingsWindow.identifier)
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}

extension AppearanceMode {
    /// `nil` means "inherit from macOS".
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@main
struct PortsideApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var preferences: Preferences
    @StateObject private var store: ServiceStore
    @StateObject private var runner: ServerRunner
    @StateObject private var monitor: ResourceMonitor
    @StateObject private var share: ShareManager
    @StateObject private var node = NodeManager()

    init() {
        // `Portside --scan` must exit before any window or run loop exists.
        CLI.handleIfRequested()

        let preferences = Preferences()
        _preferences = StateObject(wrappedValue: preferences)
        _store = StateObject(wrappedValue: ServiceStore(preferences: preferences))
        _runner = StateObject(wrappedValue: ServerRunner())
        _monitor = StateObject(wrappedValue: ResourceMonitor())
        _share = StateObject(wrappedValue: ShareManager())
    }

    var body: some Scene {
        WindowGroup("Portside") {
            MainWindow()
                .environmentObject(store)
                .environmentObject(preferences)
                .environmentObject(runner)
                .environmentObject(monitor)
                .environmentObject(share)
                .environmentObject(node)
                .preferredColorScheme(preferences.appearance.colorScheme)
                .task {
                    monitor.start()
                    store.startPolling()
                    await store.rescanProjects()
                    monitor.track(store.services.map(\.pid))
                }
        }
        .defaultSize(width: 1120, height: 720)
        .windowResizability(.contentMinSize)
        // No title bar: the content is the window. Traffic lights float over the
        // sidebar, and the transparent strip above the content still drags.
        .windowStyle(.hiddenTitleBar)
        .commands {
            SettingsCommands()

            // A single-window utility has no use for New Window.
            CommandGroup(replacing: .newItem) {}

            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    NSWorkspace.shared.open(AppLinks.releases)
                }

            }

            CommandMenu("Projects") {
                Button("Rescan Folders") {
                    Task { await store.rescanProjects() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .help) {
                Link("Portside on GitHub", destination: AppLinks.repository)
            }
        }

        Window("Settings", id: SettingsWindow.identifier) {
            SettingsView()
                .environmentObject(preferences)
                .environmentObject(node)
                .preferredColorScheme(preferences.appearance.colorScheme)
        }
        .defaultSize(width: 520, height: 760)
        .windowResizability(.contentSize)
    }
}
