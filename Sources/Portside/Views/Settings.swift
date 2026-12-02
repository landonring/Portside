import SwiftUI
import AppKit
import NodeSupport

/// One installed application that claims to handle http URLs.
struct BrowserOption: Identifiable, Hashable {
    let path: String
    let name: String

    var id: String { path }
}

enum BrowserCatalog {
    /// Asks Launch Services which apps can open a web URL, which is a better
    /// answer than a hardcoded list of the usual suspects.
    static func installed() -> [BrowserOption] {
        guard let probe = URL(string: "https://example.com") else { return [] }

        var seen = Set<String>()
        var options: [BrowserOption] = []

        for url in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            guard !name.isEmpty, name != "Portside", !seen.contains(name) else { continue }
            seen.insert(name)
            options.append(BrowserOption(path: url.path, name: name))
        }

        return options.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var node: NodeManager
    @State private var browsers: [BrowserOption] = []

    var body: some View {
        VStack(spacing: 0) {
            header

            Form {
                Section {
                    PillPicker(
                        options: AppearanceMode.allCases,
                        title: { $0.label },
                        symbol: { $0.symbol },
                        selection: $preferences.appearance
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text("Portside follows the system by default. Pick Light or Dark to keep the app fixed regardless of the rest of macOS.")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } header: {
                    Text("Appearance")
                }

                Section {
                    Picker("Refresh every", selection: $preferences.refreshInterval) {
                        Text("1 second").tag(1.0)
                        Text("2 seconds").tag(2.0)
                        Text("5 seconds").tag(5.0)
                        Text("10 seconds").tag(10.0)
                    }

                    Text("Ports and the project list refresh on this interval. CPU and GPU update every second.")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Scanning")
                }

                Section {
                    ForEach(preferences.extraScanRoots, id: \.self) { path in
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Palette.steel)
                            Text(abbreviate(path))
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Button {
                                preferences.extraScanRoots.removeAll { $0 == path }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Stop scanning this folder")
                        }
                    }

                    Button("Add Folder…") { addFolder() }
                        .controlSize(.small)
                } header: {
                    Text("Project folders")
                } footer: {
                    Text("Portside always scans Desktop, Documents, Downloads, Developer, Projects, Code and a few others. Add folders here to include more.")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Section {
                    Toggle("Group services by project folder", isOn: $preferences.groupByProject)
                    Toggle("Show system and background listeners", isOn: $preferences.showSystemListeners)

                    Text("System listeners are hidden by default so the list stays limited to things you started.")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Display")
                }

                Section {
                    if node.runtimes.isEmpty {
                        Text(node.systemVersion.map { "No versions installed by Portside. This Mac has \($0)." }
                            ?? "No Node versions installed by Portside.")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(node.runtimes) { runtime in
                            HStack(spacing: 7) {
                                Image(systemName: "shippingbox.fill")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Palette.steel)
                                Text(runtime.displayVersion)
                                    .font(.system(size: 11, design: .monospaced))
                                Text(node.sizeText(for: runtime))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Button {
                                    remove(runtime)
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove Node \(runtime.displayVersion)")
                            }
                        }
                    }

                    Button("Reveal Node folder") {
                        let folder = NodeInstaller.rootDirectory
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([folder])
                    }
                    .controlSize(.small)
                } header: {
                    Text("Node versions")
                } footer: {
                    Text("When a project needs a Node this Mac does not have, Portside offers to download the official build here and runs that project with it. Your system Node is never changed.")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Section {
                    Picker("Open URLs in", selection: $preferences.openTargetPath) {
                        Text("System default browser").tag("")
                        ForEach(pickerOptions) { browser in
                            Text(browser.name).tag(browser.path)
                        }
                    }
                } header: {
                    Text("Links")
                }

                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Portside \(version)")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            Text("Every local service, grouped by project.")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Link("View on GitHub", destination: AppLinks.repository)
                            .font(.system(size: 11, design: .monospaced))
                    }
                } header: {
                    Text("About")
                }
            }
            .formStyle(.grouped)
            .font(.system(size: 12, design: .monospaced))
        }
        // A fixed height so the grouped form scrolls instead of growing past a
        // laptop screen.
        .frame(width: 520, height: 760)
        .background(AppBackground())
        // Borderless here too, so the pane does not show its title twice.
        .background(WindowConfigurator().allowsHitTesting(false))
        .onAppear {
            if browsers.isEmpty { browsers = BrowserCatalog.installed() }
            node.loadSystemNodeIfNeeded()
            node.refreshRuntimes()
        }
    }

    private func remove(_ runtime: NodeRuntime) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove Node \(runtime.displayVersion)?"
        alert.informativeText = "Projects using it will be asked before a replacement is installed."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try node.remove(runtime)
        } catch {
            let failure = NSAlert()
            failure.alertStyle = .critical
            failure.messageText = "Could not remove Node \(runtime.displayVersion)"
            failure.informativeText = error.localizedDescription
            failure.runModal()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Palette.accent)
                .frame(width: 30, height: 30)
                .overlay(
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Palette.onAccent)
                )

            VStack(alignment: .leading, spacing: 0) {
                Text("Settings")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                Text("Portside")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 18)
        // Clears the traffic lights on the borderless pane.
        .padding(.top, 30)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.2"
    }

    /// Keeps the stored browser selectable even if it has since been uninstalled,
    /// so the picker never shows a blank selection.
    private var pickerOptions: [BrowserOption] {
        let stored = preferences.openTargetPath
        guard !stored.isEmpty, !browsers.contains(where: { $0.path == stored }) else {
            return browsers
        }
        let fallbackName = FileManager.default.displayName(atPath: stored)
        return browsers + [BrowserOption(path: stored, name: fallbackName)]
    }

    private func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Scan"
        panel.message = "Choose folders containing projects Portside should offer to start."

        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !preferences.extraScanRoots.contains(url.path) {
            preferences.extraScanRoots.append(url.path)
        }
    }
}
