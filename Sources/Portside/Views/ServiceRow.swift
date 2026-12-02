import SwiftUI
import AppKit

extension Color {
    /// A colour that adapts to the current appearance. Needed for status text,
    /// where a single vivid tint cannot serve both a white and a dark window.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

extension Health {
    /// One amber for every "this needs attention" state, so the row, the badge
    /// and the failure box cannot drift apart.
    static let warning = Color(red: 0.95, green: 0.55, blue: 0.20)

    var color: Color {
        switch self {
        case .checking: return Color.secondary.opacity(0.45)
        case .up: return Palette.green
        case .refusing: return Palette.red
        case .unreachable: return Palette.amber
        }
    }

    /// The same states as readable body text. The tints above are tuned for dots
    /// and tiles; as 11 pt text on a white window they measure under 3:1, so the
    /// light values here are darkened to clear 4.5:1 and the dark ones brightened.
    var textColor: Color {
        switch self {
        case .checking:
            return .secondary
        case .up:
            return Color(light: NSColor(srgbRed: 0.07, green: 0.45, blue: 0.26, alpha: 1),
                         dark: NSColor(srgbRed: 0.36, green: 0.85, blue: 0.58, alpha: 1))
        case .refusing:
            return Color(light: NSColor(srgbRed: 0.72, green: 0.16, blue: 0.12, alpha: 1),
                         dark: NSColor(srgbRed: 0.97, green: 0.48, blue: 0.36, alpha: 1))
        case .unreachable:
            return Color(light: NSColor(srgbRed: 0.56, green: 0.33, blue: 0.02, alpha: 1),
                         dark: NSColor(srgbRed: 0.96, green: 0.75, blue: 0.30, alpha: 1))
        }
    }

    /// The warning amber, as text rather than as an indicator.
    static let warningText = Color(
        light: NSColor(srgbRed: 0.56, green: 0.33, blue: 0.02, alpha: 1),
        dark: NSColor(srgbRed: 0.96, green: 0.75, blue: 0.30, alpha: 1)
    )
}

extension ProjectKind {
    var tint: Color {
        switch self {
        case .next, .nuxt, .node, .reactScripts, .expo:
            return Color(red: 0.36, green: 0.76, blue: 0.46)
        case .vite, .astro:
            return Color(red: 0.36, green: 0.48, blue: 0.64)
        case .svelte:
            return Color(red: 0.90, green: 0.36, blue: 0.20)
        case .deno:
            return Color(red: 0.30, green: 0.70, blue: 0.88)
        case .rust:
            return Color(red: 0.86, green: 0.52, blue: 0.32)
        case .python:
            return Color(red: 0.36, green: 0.56, blue: 0.90)
        case .go:
            return Color(red: 0.30, green: 0.76, blue: 0.86)
        case .ruby:
            return Color(red: 0.86, green: 0.27, blue: 0.32)
        case .swift:
            return Color(red: 0.95, green: 0.55, blue: 0.25)
        case .java:
            return Color(red: 0.80, green: 0.46, blue: 0.36)
        case .php:
            return Color(red: 0.46, green: 0.50, blue: 0.58)
        case .gitRepo, .unknown:
            return Color.secondary
        }
    }
}

/// Rounded square with the project's language glyph, optionally badged with a
/// health dot. The badge is the app's main status signal at a glance.
struct KindTile: View {
    let symbol: String
    let tint: Color
    var health: Health?
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [tint.opacity(0.28), tint.opacity(0.12)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 1)
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold, design: .monospaced))
                    .foregroundStyle(tint)
            )
            .overlay(alignment: .bottomTrailing) {
                if let health {
                    Circle()
                        .fill(health.color)
                        .frame(width: size * 0.34, height: size * 0.34)
                        .overlay(
                            Circle().strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: 1.5)
                        )
                        .offset(x: size * 0.06, y: size * 0.06)
                }
            }
            .accessibilityLabel(health?.label ?? "")
    }
}

/// A short inline badge for the project kind or a status.
struct KindBadge: View {
    let symbol: String
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            // The glyph carries the colour; the label stays readable. A tinted
            // label at this size measured under 3:1 on white.
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.85))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 0.5))
    }
}

/// Colour for a CPU percentage: quiet when idle, warm as it gets busy.
enum LoadColor {
    static func tint(for percent: Double) -> Color {
        if percent < 1 { return .secondary }
        if percent < 25 { return Palette.steel }
        if percent < 60 { return Palette.amber }
        return Palette.red
    }
}

/// The one row a project's worth of listeners collapses into: a name, how many
/// ports it opened, and the group's combined load.
struct GroupHeaderRow: View {
    let title: String
    let kind: String?
    let count: Int
    let cpu: Double
    let memory: UInt64
    let symbol: String
    let tint: Color
    var health: Health?
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button(action: onToggle) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide ports" : "Show ports")

            KindTile(symbol: symbol, tint: tint, health: health)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(subtitle)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            RowMetrics(
                cpu: cpu,
                memory: ByteCountFormatter.string(fromByteCount: Int64(memory), countStyle: .memory)
            )
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(isExpanded ? "Collapse ports" : "Show ports")
    }

    private var subtitle: String {
        let ports = "\(count) ports"
        guard let kind, !kind.isEmpty else { return ports }
        return "\(ports) · \(kind)"
    }
}

/// One row in the sidebar's running list.
struct ServiceRow: View {
    let service: Service
    let showsProjectName: Bool
    var cpu: Double?
    var sparkline: [Double] = []

    var body: some View {
        HStack(spacing: 9) {
            KindTile(
                symbol: service.kindSymbol,
                tint: service.project?.kind.tint ?? Color.secondary,
                health: service.health
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(subtitle)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // A small trace uses the middle of a wide sidebar for something
            // that changes, instead of leaving it empty.
            if sparkline.count > 1 {
                Sparkline(values: sparkline, tint: LoadColor.tint(for: cpu ?? 0))
                    .frame(width: 46, height: 14)
            }

            Spacer(minLength: 6)

            RowMetrics(cpu: cpu, memory: service.memoryText)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var title: String {
        showsProjectName
            ? service.displayName
            : "\(service.kindLabel) · :\(service.port)"
    }

    private var subtitle: String {
        showsProjectName
            ? service.shortSubtitle
            : "\(service.processName) · \(service.uptimeText)"
    }
}

/// The CPU and memory column shared by a service row and a group row.
struct RowMetrics: View {
    let cpu: Double?
    let memory: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 1.5) {
            if let cpu {
                Text(cpu < 10 ? String(format: "%.1f%%", cpu) : String(format: "%.0f%%", cpu))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(LoadColor.tint(for: cpu))
            }

            Text(memory)
                .font(.system(size: 9.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.6))
        }
    }
}
