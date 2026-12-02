import SwiftUI
import NodeSupport

/// Asks before downloading a Node version, then shows the download's progress.
///
/// The sheet exists because the alternative — silently pulling 50 MB over the
/// network — is not something an app should do to someone's Mac.
struct NodeInstallSheet: View {
    let prompt: NodeManager.Prompt
    let onLaunch: (String?) -> Void

    @EnvironmentObject private var node: NodeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    requirementCard

                    VStack(alignment: .leading, spacing: 6) {
                        Text(explanation)
                            .fixedSize(horizontal: false, vertical: true)

                        if !isReuse {
                            Text("About 50 MB over the network. Remove it any time in Settings.")
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.system(size: 11, design: .monospaced))

                    if case .working(let progress) = node.installState {
                        progressBlock(progress)
                    }

                    if case .failed(let message) = node.installState {
                        errorBlock(message)
                    }
                }
                .padding(22)
            }
            .frame(maxHeight: 380)

            Divider().opacity(0.45)

            footer
        }
        .frame(width: 560)
        .background(AppBackground())
        // Escape and the close button must not walk away from a running install.
        .interactiveDismissDisabled(node.installState.isWorking)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            KindTile(symbol: "shippingbox.fill", tint: Palette.steel, size: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var isReuse: Bool { prompt.existing != nil }

    private var title: String {
        switch node.installState {
        case .idle:
            return isReuse
                ? "Use Node \(prompt.versionText)?"
                : "Install Node \(prompt.versionText)?"
        case .working(let progress):
            return progress.headline
        case .failed:
            return "Could not install Node"
        }
    }

    private var subtitle: String {
        switch node.installState {
        case .idle:
            let verb = prompt.trigger == .afterFailure ? "stopped because it needs" : "needs"
            return "\(prompt.project.name) \(verb) \(prompt.requirement.summary)."
        case .working(let progress):
            return progress.detail
        case .failed:
            return "\(prompt.project.name) still needs \(prompt.requirement.summary)."
        }
    }

    // MARK: - Content

    private var requirementCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            DetailRow(
                label: "Needs",
                value: "\(prompt.requirement.summary) · \(prompt.requirement.source.label)"
            )
            Divider().opacity(0.4)
            DetailRow(label: "On this Mac", value: prompt.current ?? "No Node.js found")
            Divider().opacity(0.4)
            DetailRow(label: isReuse ? "Installed" : "Will install", value: cardValue)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    private var cardValue: String {
        if let runtime = prompt.existing {
            return "\(runtime.displayVersion) · Application Support"
        }
        guard let release = prompt.release else { return "—" }
        let flavor = release.lts.map { "LTS \($0)" } ?? "Current"
        return "\(release.displayVersion) · \(flavor) · macOS \(NodeCatalog.architecture)"
    }

    private var explanation: String {
        let scope = prompt.current == nil
            ? "It is used only for \(prompt.project.name)."
            : "It is used only for \(prompt.project.name); the Node already on this Mac is not changed."

        if prompt.existing != nil {
            return "This version is already installed by Portside. \(scope)"
        }
        return """
        Portside downloads this version from nodejs.org, checks it against the SHA-256 the Node \
        project publishes, and keeps it in Application Support. \(scope)
        """
    }

    private func progressBlock(_ progress: NodeManager.Progress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fraction = progress.fraction {
                ProgressView(value: min(1, max(0, fraction)))
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
            }
        }
    }

    private func errorBlock(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Health.warning)

            Text(message)
                .font(.system(size: 11, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Health.warning.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Health.warning.opacity(0.30), lineWidth: 1)
        )
    }

    // MARK: - Footer

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 8) {
            switch node.installState {
            case .working:
                Button("Cancel", action: node.cancelInstall)
                    .buttonStyle(SoftButtonStyle())

            case .failed:
                Button("Try Again") { primaryAction() }
                    .buttonStyle(ProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)

                if let current = prompt.current {
                    Button("Start with \(current)") {
                        node.decline(prompt)
                        onLaunch(nil)
                    }
                    .buttonStyle(SoftButtonStyle())
                }

                Button("Cancel") { node.dismissPrompt() }
                    .buttonStyle(SoftButtonStyle())

            case .idle:
                Button(isReuse ? "Use Node" : "Install Node") { primaryAction() }
                    .buttonStyle(ProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .help(isReuse
                        ? "Use the Node already installed by Portside for \(prompt.project.name)."
                        : "Download Node \(prompt.versionText) and start \(prompt.project.name) with it.")

                if let current = prompt.current {
                    Button("Start with \(current)") {
                        node.decline(prompt)
                        onLaunch(nil)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .help("Run with the Node already on this Mac, even though the project asks for a newer one.")
                }

                Button("Cancel") { node.dismissPrompt() }
                    .buttonStyle(SoftButtonStyle())
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
    }

    private func primaryAction() {
        if let runtime = prompt.existing {
            node.adopt(runtime, for: prompt.project)
            onLaunch(runtime.binDirectory)
            return
        }

        node.install(prompt) { runtime in
            node.prompt = nil
            onLaunch(runtime.binDirectory)
        }
    }
}
