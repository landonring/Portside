import SwiftUI

/// Detail pane for a whole project: the ports it holds, together, rather than
/// one socket at a time.
struct GroupDetail: View {
    let group: ServiceGroup
    let onStop: (Service) -> Void

    @EnvironmentObject private var store: ServiceStore
    @EnvironmentObject private var monitor: ResourceMonitor
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        ScrollView {
            GroupDetailBody(group: group, onStop: onStop)
        }
        .background(Color.clear)
    }
}

struct GroupDetailBody: View {
    let group: ServiceGroup
    let onStop: (Service) -> Void

    @EnvironmentObject private var store: ServiceStore
    @EnvironmentObject private var monitor: ResourceMonitor
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            metrics
            portsCard
            actions
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            KindTile(
                symbol: primary?.kindSymbol ?? "folder",
                tint: primary?.project?.kind.tint ?? Palette.slate,
                health: worstHealth,
                size: 54
            )

            VStack(alignment: .leading, spacing: 7) {
                Text(group.title)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .lineLimit(2)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    KindBadge(
                        symbol: "square.stack.3d.up",
                        text: "\(group.services.count) ports",
                        tint: primary?.project?.kind.tint ?? .secondary
                    )
                    if let kind = primary?.project?.kind.label {
                        KindBadge(symbol: primary?.kindSymbol ?? "folder", text: kind, tint: .secondary)
                    }
                }

                Text(pathText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)

            if let url = openable?.openURL {
                Button {
                    URLOpener.open(url, preferredBrowserPath: preferences.openTargetPath)
                } label: {
                    Label("Open", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(ProminentButtonStyle())
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }

    // MARK: - Metrics

    private var metrics: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 148), spacing: 10)],
            spacing: 10
        ) {
            MetricCard(
                title: "CPU",
                value: String(format: cpuTotal < 10 ? "%.1f%%" : "%.0f%%", cpuTotal),
                symbol: "cpu",
                caption: "all ports",
                tint: LoadColor.tint(for: cpuTotal)
            )

            MetricCard(
                title: "Memory",
                value: memoryText,
                symbol: "memorychip",
                caption: "resident",
                tint: Palette.slate
            )

            MetricCard(
                title: "Ports",
                value: "\(group.services.count)",
                symbol: "square.stack.3d.up",
                caption: "listening",
                tint: Palette.steel
            )

            MetricCard(
                title: "Uptime",
                value: Service.durationText(uptime),
                symbol: "clock",
                caption: "oldest port",
                tint: Palette.steel
            )
        }
    }

    // MARK: - Ports

    private var portsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel(text: "Ports")
                Spacer()
                Text("click one to inspect it")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 6)

            ForEach(Array(group.services.enumerated()), id: \.element.id) { index, service in
                if index > 0 {
                    Divider().opacity(0.4)
                }

                Button {
                    store.select(service)
                } label: {
                    HStack(spacing: 9) {
                        Circle()
                            .fill(service.health.color)
                            .frame(width: 6, height: 6)

                        Text(":\(String(service.port))")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .frame(width: 68, alignment: .leading)

                        Text(service.processName)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        Text(service.uptimeText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Text(service.memoryText)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 76, alignment: .trailing)
                    }
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    // MARK: - Actions

    private var actions: some View {
        HStack(spacing: 8) {
            if let openable {
                Button {
                    ServiceActions.copyToPasteboard(openable.urlString)
                } label: {
                    Label("Copy URL", systemImage: "doc.on.doc")
                }
                .buttonStyle(SoftButtonStyle())
            }

            Button {
                ServiceActions.reveal(path: folderPath)
            } label: {
                Label("Reveal", systemImage: "folder")
            }
            .buttonStyle(SoftButtonStyle())

            Spacer(minLength: 8)

            if let first = group.services.first {
                Button(role: .destructive) {
                    onStop(first)
                } label: {
                    Label("Stop :\(String(first.port))", systemImage: "stop.fill")
                }
                .buttonStyle(DestructiveButtonStyle())
                .help("Stop the first port; every port has its own Stop in the list.")
            }
        }
    }

    // MARK: - Derived

    private var primary: Service? {
        group.services.first
    }

    /// The service a person most likely wants: an HTTP port, lowest number.
    private var openable: Service? {
        group.services
            .filter { $0.respondsToHTTP }
            .min { $0.port < $1.port }
            ?? group.services.min { $0.port < $1.port }
    }

    private var folderPath: String {
        primary?.project?.path ?? primary?.cwd ?? NSHomeDirectory()
    }

    private var pathText: String {
        if let project = primary?.project { return project.displayPath }
        return primary?.cwd.isEmpty == false ? primary!.cwd : "No project folder detected"
    }

    private var cpuTotal: Double {
        group.services.reduce(0) { $0 + (monitor.cpu[$1.pid] ?? 0) }
    }

    private var memoryTotal: UInt64 {
        group.services.reduce(UInt64(0)) { $0 + $1.memoryBytes }
    }

    private var memoryText: String {
        ByteCountFormatter.string(fromByteCount: Int64(memoryTotal), countStyle: .memory)
    }

    private var uptime: TimeInterval {
        guard let oldest = group.services.map(\.startDate).min() else { return 0 }
        return Date().timeIntervalSince(oldest)
    }

    private var worstHealth: Health? {
        let rank: [Health: Int] = [.up: 0, .checking: 1, .unreachable: 2, .refusing: 3]
        return group.services.map(\.health).max { (rank[$0] ?? 0) < (rank[$1] ?? 0) }
    }
}
