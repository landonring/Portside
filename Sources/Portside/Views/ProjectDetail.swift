import SwiftUI
import NodeSupport

/// Detail pane for a discovered project that is not currently running.
struct ProjectDetail: View {
    let project: RunnableProject
    let state: ServerRunner.State
    let onStart: () -> Void
    let onStop: () -> Void
    let onRescan: () -> Void

    var body: some View {
        ScrollView {
            ProjectDetailBody(
                project: project,
                state: state,
                onStart: onStart,
                onStop: onStop,
                onRescan: onRescan
            )
        }
        .background(Color.clear)
    }
}

/// The scrollable content on its own, so it can be laid out without a viewport.
struct ProjectDetailBody: View {
    let project: RunnableProject
    let state: ServerRunner.State
    let onStart: () -> Void
    let onStop: () -> Void
    let onRescan: () -> Void

    @EnvironmentObject private var node: NodeManager
    @EnvironmentObject private var store: ServiceStore

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            commandCard
            controls
            if case .failed(let reason) = state {
                failureBox(reason)
            }
            details
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            KindTile(symbol: project.kind.symbolName, tint: project.kind.tint, size: 54)

            VStack(alignment: .leading, spacing: 7) {
                Text(project.name)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .lineLimit(2)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    KindBadge(
                        symbol: project.kind.symbolName,
                        text: project.kind.label,
                        tint: project.kind.tint
                    )
                    KindBadge(symbol: "circle.fill", text: stateLabel, tint: stateColor)
                }

                Text(project.displayPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)
        }
    }

    private var stateLabel: String {
        switch state {
        case .idle: return "Ready to start"
        case .starting: return "Starting…"
        case .running(let pid): return "Running · pid \(pid)"
        case .failed: return "Failed to start"
        }
    }

    private var stateColor: Color {
        switch state {
        case .idle: return .secondary
        case .starting: return Palette.steel
        case .running: return Health.up.textColor
        case .failed: return Health.warningText
        }
    }

    private var commandCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "Start command")

            HStack(spacing: 9) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.steel)

                Text(project.command)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var controls: some View {
        HStack(spacing: 8) {
            switch state {
            case .starting:
                Button {} label: {
                    Label("Starting…", systemImage: "hourglass")
                }
                .buttonStyle(ProminentButtonStyle(fill: Palette.slate))
                .disabled(true)

                Button(role: .destructive, action: onStop) {
                    Label("Cancel", systemImage: "stop.fill")
                }
                .buttonStyle(DestructiveButtonStyle())

            case .running:
                Button(role: .destructive, action: onStop) {
                    Label("Stop server", systemImage: "stop.fill")
                }
                .buttonStyle(ProminentButtonStyle(fill: Palette.red, foreground: .white))

            case .failed:
                Button(action: onStart) {
                    Label("Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(ProminentButtonStyle())

            case .idle:
                Button(action: onStart) {
                    Label("Start server", systemImage: "play.fill")
                }
                .buttonStyle(ProminentButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
            }

            Button {
                ServiceActions.reveal(path: project.path)
            } label: {
                Label("Reveal", systemImage: "folder")
            }
            .buttonStyle(SoftButtonStyle())

            Button(action: onRescan) {
                Label("Rescan", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(SoftButtonStyle())

            Spacer(minLength: 0)
        }
    }

    private func failureBox(_ reason: String) -> some View {
        let tail = ServerRunner.logTail(for: project)
        let nodeRequirement = NodeRequirement.inferred(fromLog: tail)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Health.warning)
                Text(reason)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                Spacer(minLength: 0)
            }

            if let nodeRequirement {
                HStack(spacing: 8) {
                    Text("\(project.name) needs \(nodeRequirement.summary).")
                        .font(.system(size: 11, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        Task {
                            if let message = await node.offerRepair(for: project, log: tail, force: true) {
                                store.reportStatus(message)
                            }
                        }
                    } label: {
                        Label("Install Node", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(SoftButtonStyle())
                }
            }

            if !tail.isEmpty {
                Text(tail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(14)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Health.warning.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Health.warning.opacity(0.30), lineWidth: 1)
        )
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Project")
                .padding(.bottom, 4)

            DetailRow(label: "Folder", value: project.displayPath)
            Divider().opacity(0.4)
            DetailRow(label: "Detected as", value: project.kind.label)
            if let script = project.script {
                Divider().opacity(0.4)
                DetailRow(label: "Script", value: script)
            }
            if let nodeSummary = node.nodeSummary(for: project) {
                Divider().opacity(0.4)
                DetailRow(label: "Node", value: nodeSummary)
            }
            Divider().opacity(0.4)
            DetailRow(label: "Log", value: ServerRunner.logURL(for: project).lastPathComponent)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}
