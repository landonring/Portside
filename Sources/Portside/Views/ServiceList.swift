import SwiftUI

/// Sidebar: brand, machine meters, filter, running groups, startable projects.
///
/// A project that opens a dozen sockets — a Vite server with workerd workers,
/// say — collapses to one row with its combined load, so starting one folder
/// never reads as having started a dozen things.
struct ServiceList: View {
    @EnvironmentObject private var store: ServiceStore
    @EnvironmentObject private var runner: ServerRunner
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var monitor: ResourceMonitor

    let onStop: (Service) -> Void
    let onStart: (RunnableProject) -> Void
    let onRescan: () -> Void
    let onOpenSettings: () -> Void

    @State private var expandedGroups: Set<String> = []

    var body: some View {
        content
            .onAppear(perform: revealSelection)
            .onChange(of: store.selection) { _ in revealSelection() }
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            searchField

            if hasNothingToShow {
                emptyList
            } else {
                list
            }

            footer
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - Chrome

    private var header: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Palette.accent)
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(Palette.onAccent)
                    )

                VStack(alignment: .leading, spacing: 0) {
                    Text("Portside")
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                    Text(summaryLine)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(CircleIconButtonStyle(tint: .secondary))
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
            }

            HStack(spacing: 16) {
                RingMeter(label: "CPU", value: monitor.machine.cpu, tint: Palette.steel)
                RingMeter(label: "GPU", value: monitor.machine.gpu, tint: Palette.slate)

                Spacer(minLength: 0)

                Text("THIS MAC")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .kerning(0.7)
                    .foregroundStyle(Color.primary.opacity(0.6))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
        }
        .padding(.horizontal, 14)
        // Clears the traffic lights, which float over a borderless window.
        .padding(.top, 32)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)

            TextField("Filter services and projects", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .onExitCommand { store.query = "" }

            if !store.query.isEmpty {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var list: some View {
        List(selection: $store.selection) {
            if !groups.isEmpty {
                Section {
                    if preferences.groupByProject {
                        ForEach(groups) { group in
                            groupedRows(group)
                        }
                    } else {
                        ForEach(store.visibleServices) { service in
                            serviceRow(service, showsProjectName: true, indented: false)
                        }
                    }
                } header: {
                    // Grouped, the count is projects — the port total lives on
                    // each row, and "12" above one row was the complaint.
                    sectionHeader(
                        "Running",
                        count: preferences.groupByProject ? groups.count : store.visibleServices.count
                    )
                }
            }

            if !discoverableProjects.isEmpty {
                Section {
                    ForEach(discoverableProjects) { project in
                        ProjectRow(
                            project: project,
                            state: runner.state(for: project),
                            onStart: { self.onStart(project) }
                        )
                        .tag(ServiceStore.projectPrefix + project.path)
                        .contextMenu {
                            Button("Start Server") { self.onStart(project) }
                            Button("Reveal in Finder") { ServiceActions.reveal(path: project.path) }
                            Button("Copy Start Command") {
                                ServiceActions.copyToPasteboard(project.command)
                            }
                        }
                    }
                } header: {
                    sectionHeader("Projects", count: discoverableProjects.count)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .tint(Palette.accent)
    }

    /// A single-service project is a plain row; anything larger folds into a
    /// header that can be opened to inspect every port it holds.
    @ViewBuilder
    private func groupedRows(_ group: ServiceGroup) -> some View {
        if group.services.count == 1, let service = group.services.first {
            // The name has to stay: a single-port project is still a project.
            serviceRow(service, showsProjectName: true, indented: false)
        } else {
            GroupHeaderRow(
                title: group.title,
                // The path truncates to noise at this width; the kind is
                // what tells one project's row apart from another.
                kind: group.services.first?.project?.kind.label,
                count: group.services.count,
                cpu: group.services.reduce(0) { $0 + (monitor.cpu[$1.pid] ?? 0) },
                memory: group.services.reduce(UInt64(0)) { $0 + $1.memoryBytes },
                symbol: group.services.first?.kindSymbol ?? "folder",
                tint: group.services.first?.project?.kind.tint ?? Palette.slate,
                health: worstHealth(in: group.services),
                isExpanded: expandedGroups.contains(group.id),
                onToggle: {
                    withAnimation(.easeOut(duration: 0.16)) { toggle(group.id) }
                }
            )
            .tag(ServiceStore.groupPrefix + group.id)

            if expandedGroups.contains(group.id) {
                ForEach(group.services) { service in
                    serviceRow(service, showsProjectName: false, indented: true)
                }
            }
        }
    }

    private func serviceRow(
        _ service: Service,
        showsProjectName: Bool,
        indented: Bool
    ) -> some View {
        ServiceRow(
            service: service,
            showsProjectName: showsProjectName,
            cpu: monitor.cpu[service.pid],
            sparkline: monitor.sparkline(for: service.pid)
        )
        .tag(ServiceStore.servicePrefix + service.id)
        .padding(.leading, indented ? 14 : 0)
        .contextMenu {
            if let url = service.openURL {
                Button("Open in Browser") {
                    URLOpener.open(url, preferredBrowserPath: preferences.openTargetPath)
                }
                Button("Copy URL") {
                    ServiceActions.copyToPasteboard(service.urlString)
                }
                Divider()
            }
            Button("Reveal in Finder") {
                ServiceActions.revealInFinder(service)
            }
            Divider()
            Button("Stop Service") {
                onStop(service)
            }
        }
    }

    /// Keeps the selected port on screen when the app picks one for you.
    private func revealSelection() {
        guard let selection = store.selection,
              selection.hasPrefix(ServiceStore.servicePrefix) else { return }
        let id = String(selection.dropFirst(ServiceStore.servicePrefix.count))

        for group in groups where group.services.count > 1 {
            if group.services.contains(where: { $0.id == id }) {
                expandedGroups.insert(group.id)
            }
        }
    }

    private func toggle(_ groupID: String) {
        if expandedGroups.contains(groupID) {
            expandedGroups.remove(groupID)
            // Collapsing a group hides its rows, so a port selected inside it
            // would leave the detail pane pointing at nothing on screen.
            if let group = groups.first(where: { $0.id == groupID }),
               let selection = store.selection,
               selection.hasPrefix(ServiceStore.servicePrefix) {
                let id = String(selection.dropFirst(ServiceStore.servicePrefix.count))
                if group.services.contains(where: { $0.id == id }) {
                    store.selection = nil
                }
            }
        } else {
            expandedGroups.insert(groupID)
        }
    }

    /// The most serious state in a group, for the badge on its tile.
    private func worstHealth(in services: [Service]) -> Health? {
        let rank: [Health: Int] = [.up: 0, .checking: 1, .unreachable: 2, .refusing: 3]
        return services.map(\.health).max { (rank[$0] ?? 0) < (rank[$1] ?? 0) }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .kerning(0.8)
                .textCase(.uppercase)
                .foregroundStyle(.secondary)

            Text("\(count)")
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }

    private var emptyList: some View {
        PlaceholderView(
            symbol: store.query.isEmpty ? "dot.radiowaves.left.and.right" : "magnifyingglass",
            title: store.query.isEmpty ? "Nothing to show" : "No matches",
            message: store.query.isEmpty
                ? "Start a server, or let Portside run one of your projects."
                : "Try another search term.",
            actionTitle: store.query.isEmpty ? "Scan for projects" : nil,
            action: store.query.isEmpty ? onRescan : nil
        )
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let status = store.statusMessage {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Palette.steel)
                        .padding(.top, 1)

                    Text(status)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 6) {
                if store.isRefreshing || store.isDiscovering {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.65)
                        .frame(width: 10, height: 10)
                } else {
                    Circle()
                        .fill(Health.up.color)
                        .frame(width: 5, height: 5)
                }

                Text(footerText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.primary.opacity(0.6))
                    .lineLimit(1)

                Spacer(minLength: 0)

                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(CircleIconButtonStyle(tint: .secondary))
                .help("Refresh now (⌘R)")
                .keyboardShortcut("r", modifiers: .command)

                Button(action: onRescan) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(CircleIconButtonStyle(tint: .secondary))
                .help("Rescan project folders (⇧⌘R)")
                .disabled(store.isDiscovering)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Rectangle()
                .fill(Color.primary.opacity(0.025))
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 1)
                }
        )
    }

    // MARK: - Derived

    private var groups: [ServiceGroup] {
        ServiceGrouping.groups(from: store.visibleServices, grouped: preferences.groupByProject)
    }

    private var discoverableProjects: [RunnableProject] {
        store.discoverableProjects
    }

    private var hasNothingToShow: Bool {
        // `groups` is never empty when grouping is off — the synthetic "all
        // services" bucket exists even with zero services — so the test is on
        // what is actually in the list.
        store.visibleServices.isEmpty
            && discoverableProjects.isEmpty
            && (store.hasScanned || store.hasDiscovered)
    }

    private var summaryLine: String {
        let running = store.services.count
        let ready = store.discoverableProjects.count
        if running == 0 && ready == 0 { return "Watching this Mac" }
        return "\(running) running · \(ready) ready to start"
    }

    private var footerText: String {
        guard store.hasScanned else { return "Scanning…" }

        let running = store.services.count
        let available = store.discoverableProjects.count
        if running == 0 && available == 0 { return "Nothing running or discovered" }

        if preferences.groupByProject {
            let projects = groups.count
            var text = "\(projects) project\(projects == 1 ? "" : "s") · \(running) port\(running == 1 ? "" : "s")"
            if available > 0 { text += " · \(available) startable" }
            return text
        }

        var text = "\(running) running"
        if available > 0 { text += " · \(available) startable" }
        return text
    }
}
