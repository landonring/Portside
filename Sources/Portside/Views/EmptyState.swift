import SwiftUI

/// The centred "nothing here yet" panel used by every empty state.
struct PlaceholderView: View {
    let symbol: String
    let title: String
    let message: String
    var command: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(width: 74, height: 74)

                Circle()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    .frame(width: 74, height: 74)

                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .light, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)

                Text(message)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 330)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let command {
                Text(command)
                    .font(.system(size: 11, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                    )
                    .textSelection(.enabled)
                    .padding(.top, 2)
            }

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(SoftButtonStyle())
                    .padding(.top, 2)
            }
        }
        .padding(34)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown while the very first scan is running.
struct ScanningPlaceholder: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("Looking for services and projects…")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown when nothing is running and nothing has been discovered.
struct OnboardingView: View {
    var onRescan: () -> Void

    var body: some View {
        PlaceholderView(
            symbol: "dot.radiowaves.left.and.right",
            title: "Nothing running yet",
            message: "Portside looked for startable projects but found none. Start a server, or point Portside at a folder in Settings.",
            command: "python3 -m http.server 8000",
            actionTitle: "Scan again",
            action: onRescan
        )
    }
}

/// Shown when there are services or projects but none is selected.
struct DetailPlaceholder: View {
    var body: some View {
        PlaceholderView(
            symbol: "sidebar.left",
            title: "Select something",
            message: "Pick a running service to inspect it, or a project to start it."
        )
    }
}
