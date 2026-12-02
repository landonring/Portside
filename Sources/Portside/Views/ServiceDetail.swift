import SwiftUI
import AppKit

/// Right-hand pane: the selected service, the selected project, or an explanation.
struct DetailPane: View {
    @EnvironmentObject private var store: ServiceStore
    @EnvironmentObject private var runner: ServerRunner

    let onStopService: (Service) -> Void
    let onStartProject: (RunnableProject) -> Void
    let onStopProject: (RunnableProject) -> Void
    let onRescan: () -> Void

    var body: some View {
        if let service = store.selectedService() {
            ServiceDetail(service: service, onStop: onStopService)
        } else if let group = store.selectedGroup() {
            GroupDetail(group: group, onStop: onStopService)
        } else if let project = store.selectedProject() {
            ProjectDetail(
                project: project,
                state: runner.state(for: project),
                onStart: { onStartProject(project) },
                onStop: { onStopProject(project) },
                onRescan: onRescan
            )
        } else if !store.hasScanned {
            ScanningPlaceholder()
        } else if store.services.isEmpty && store.discoverableProjects.isEmpty {
            OnboardingView(onRescan: onRescan)
        } else {
            DetailPlaceholder()
        }
    }
}

/// Full detail for one running service.
struct ServiceDetail: View {
    let service: Service
    let onStop: (Service) -> Void

    var body: some View {
        ScrollView {
            ServiceDetailBody(service: service, onStop: onStop)
        }
        .background(Color.clear)
    }
}

/// The scrollable content on its own, so it can be laid out without a viewport.
struct ServiceDetailBody: View {
    let service: Service
    let onStop: (Service) -> Void

    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var monitor: ResourceMonitor
    @EnvironmentObject private var share: ShareManager

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            metrics
            shareCard
            details
            actions
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            KindTile(
                symbol: service.kindSymbol,
                tint: service.project?.kind.tint ?? Palette.accent,
                health: service.health,
                size: 54
            )

            VStack(alignment: .leading, spacing: 7) {
                Text(service.displayName)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .lineLimit(2)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    KindBadge(
                        symbol: service.kindSymbol,
                        text: service.kindLabel,
                        tint: service.project?.kind.tint ?? .secondary
                    )
                    KindBadge(
                        symbol: "circle.fill",
                        text: service.health.label,
                        tint: service.health.textColor
                    )
                    if service.respondsToHTTP {
                        KindBadge(symbol: "globe", text: "HTTP", tint: .secondary)
                    }
                }

                Text(directoryText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 7) {
                if let url = service.openURL {
                    Button {
                        URLOpener.open(url, preferredBrowserPath: preferences.openTargetPath)
                    } label: {
                        Label("Open", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(ProminentButtonStyle())
                    .keyboardShortcut("o", modifiers: .command)
                }

                Text("localhost:\(String(service.port))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Metrics

    private var cpuValue: Double? {
        monitor.cpu[service.pid]
    }

    private var metrics: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 148), spacing: 10)],
            spacing: 10
        ) {
            MetricCard(
                title: "CPU",
                value: cpuValue.map { String(format: $0 < 10 ? "%.1f%%" : "%.0f%%", $0) } ?? "—",
                symbol: "cpu",
                caption: "this project",
                tint: LoadColor.tint(for: cpuValue ?? 0),
                sparkline: monitor.sparkline(for: service.pid)
            )

            MetricCard(
                title: "GPU",
                value: "\(Int(monitor.machine.gpu.rounded()))%",
                symbol: "cpu.fill",
                caption: "whole Mac",
                tint: Palette.cyan
            )

            MetricCard(
                title: "Memory",
                value: service.memoryText,
                symbol: "memorychip",
                caption: "resident",
                tint: Palette.slate
            )

            MetricCard(
                title: "Uptime",
                value: service.uptimeText,
                symbol: "clock",
                caption: "pid \(String(service.pid))",
                tint: Palette.steel
            )
        }
    }

    // MARK: - Sharing

    private var shareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "wifi.router.fill")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.cyan)

                Text("Share on your Wi-Fi")
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))

                Spacer(minLength: 8)

                if share.isSharing(service) {
                    Button("Stop sharing") { share.stop(service) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            if let session = share.session(for: service) {
                HStack(alignment: .top, spacing: 14) {
                    qrImage(for: session.primaryURL)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("SESSION \(session.name.uppercased())")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .kerning(0.6)
                            .foregroundStyle(.secondary)

                        Text(session.primaryURL)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(session.localURL)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Button {
                                ServiceActions.copyToPasteboard(session.primaryURL)
                            } label: {
                                Label("Copy link", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(SoftButtonStyle())

                            if let url = URL(string: session.primaryURL) {
                                Button {
                                    // Goes through the proxy exactly as a phone
                                    // would, which makes it a real smoke test.
                                    URLOpener.open(url, preferredBrowserPath: preferences.openTargetPath)
                                } label: {
                                    Label("Test", systemImage: "arrow.up.right")
                                }
                                .buttonStyle(SoftButtonStyle())
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }

                Text("Any device on this network can open the link while the server is running. Portside forwards to \(service.probeHost):\(String(service.port)) and nothing leaves your network. If macOS asks whether Portside may accept incoming connections, allow it — a firewall that blocks them makes the link unreachable from other devices.")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Portside opens a private port on this Mac and forwards it to your server, so phones and tablets on the same Wi-Fi can open the site — even when the server only listens on localhost.")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    share.toggle(service)
                } label: {
                    Label("Create share link", systemImage: "link")
                }
                .buttonStyle(SoftButtonStyle())
            }

            if let failure = share.failure(for: service) {
                Text(failure)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Health.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    @ViewBuilder
    private func qrImage(for string: String) -> some View {
        if let image = QRCode.image(for: string) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .frame(width: 62, height: 62)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
                )
        }
    }

    // MARK: - Details

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Details")
                .padding(.bottom, 4)

            DetailRow(label: "Address", value: "\(service.displayAddress):\(String(service.port))")
            Divider().opacity(0.4)
            DetailRow(label: "Process", value: service.processName.isEmpty ? "—" : service.processName)
            Divider().opacity(0.4)
            DetailRow(label: "Executable", value: service.exePath.isEmpty ? "—" : service.exePath)
            Divider().opacity(0.4)
            DetailRow(label: "Directory", value: directoryText)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var directoryText: String {
        if let project = service.project { return project.displayPath }
        return service.cwd.isEmpty ? "—" : service.cwd
    }

    // MARK: - Actions

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                ServiceActions.copyToPasteboard(service.urlString)
            } label: {
                Label("Copy URL", systemImage: "doc.on.doc")
            }
            .buttonStyle(SoftButtonStyle())
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button {
                ServiceActions.revealInFinder(service)
            } label: {
                Label("Reveal", systemImage: "folder")
            }
            .buttonStyle(SoftButtonStyle())

            Spacer(minLength: 8)

            Button(role: .destructive) {
                onStop(service)
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(DestructiveButtonStyle())
        }
    }
}
