import SwiftUI

/// A discovered project that is not running yet, with its own Start control.
struct ProjectRow: View {
    let project: RunnableProject
    let state: ServerRunner.State
    let onStart: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 9) {
            KindTile(symbol: project.kind.symbolName, tint: project.kind.tint)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(project.name)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(project.subtitle)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            trailing
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .starting:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.6)
                .frame(width: 24, height: 24)

        case .failed:
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Health.warning)
                    .help("Last run failed. Select it to see why.")

                Button(action: onStart) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(CircleIconButtonStyle())
                .help("Try \(project.command) again")
            }

        case .running:
            Image(systemName: "circle.fill")
                .font(.system(size: 7, design: .monospaced))
                .foregroundStyle(Health.up.color)

        case .idle:
            Button(action: onStart) {
                Image(systemName: "play.fill")
                    .padding(.leading, 1)
            }
            .buttonStyle(CircleIconButtonStyle())
            .help("Start \(project.command)")
        }
    }
}
