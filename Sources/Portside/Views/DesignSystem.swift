import SwiftUI
import AppKit

/// The app's colour language: graphite on the system's own window surface.
/// Colour is reserved for state — running, warning, failure — and never used
/// as decoration.
enum Palette {
    /// The primary action. Near-black on light, near-white on dark, so the app
    /// has no hue of its own.
    static let accent = Color(
        light: NSColor(white: 0.14, alpha: 1),
        dark: NSColor(white: 0.92, alpha: 1)
    )

    static let onAccent = Color(
        light: .white,
        dark: NSColor(white: 0.07, alpha: 1)
    )

    /// Quiet blue-grey, used where two neutral bars need to be told apart.
    static let steel = Color(
        light: NSColor(srgbRed: 0.33, green: 0.41, blue: 0.52, alpha: 1),
        dark: NSColor(srgbRed: 0.62, green: 0.71, blue: 0.82, alpha: 1)
    )

    static let slate = Color(
        light: NSColor(white: 0.40, alpha: 1),
        dark: NSColor(white: 0.66, alpha: 1)
    )

    static let cyan = Color(red: 0.11, green: 0.80, blue: 0.91)
    static let green = Color(red: 0.13, green: 0.77, blue: 0.45)
    static let amber = Color(red: 0.98, green: 0.65, blue: 0.15)
    static let red = Color(red: 0.94, green: 0.30, blue: 0.32)
}


/// The window surface: the system's own window background, with nothing drawn
/// over it. No tint, no gradient, no glow.
struct AppBackground: View {
    var body: some View {
        Color(nsColor: .windowBackgroundColor)
            .ignoresSafeArea()
    }
}

/// A flat panel: a hairline outline over the window, no fill colour and no
/// shadow, so the surface underneath stays the only background.
private struct CardSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.04 : 0.028))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(scheme == .dark ? 0.11 : 0.09),
                        lineWidth: 1
                    )
            )
    }
}

extension View {
    func cardSurface(radius: CGFloat = 14) -> some View {
        modifier(CardSurface(radius: radius))
    }
}

/// The primary action: a solid graphite capsule, used for Start and Open.
struct ProminentButtonStyle: ButtonStyle {
    var fill: Color = Palette.accent
    var foreground: Color = Palette.onAccent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(foreground)
            .padding(.horizontal, 17)
            .padding(.vertical, 9)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
            .shadow(color: Color.black.opacity(configuration.isPressed ? 0.10 : 0.16), radius: 3, y: 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// A quiet capsule for secondary actions.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(.primary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.07))
            )
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// A destructive capsule that only turns red on hover.
struct DestructiveButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(isHovering ? Palette.red : .primary)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(
                    isHovering
                        ? Palette.red.opacity(configuration.isPressed ? 0.22 : 0.14)
                        : Color.primary.opacity(0.07)
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    isHovering ? Palette.red.opacity(0.35) : Color.primary.opacity(0.09),
                    lineWidth: 1
                )
            )
            .onHover { isHovering = $0 }
    }
}

/// Circular icon button used for the start affordance and inline actions.
struct CircleIconButtonStyle: ButtonStyle {
    var tint: Color = Palette.accent
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(tint)
            .frame(width: 24, height: 24)
            .background(
                Circle().fill(tint.opacity(isHovering ? 0.24 : 0.14))
            )
            .overlay(Circle().strokeBorder(tint.opacity(isHovering ? 0.45 : 0.20), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
            .onHover { isHovering = $0 }
    }
}

/// A compact line chart for a metric's recent history.
struct Sparkline: View {
    let values: [Double]
    var tint: Color = Palette.steel

    var body: some View {
        GeometryReader { geo in
            let peak = max(values.max() ?? 0, 1)
            let points = values.enumerated().map { index, value -> CGPoint in
                let x = values.count <= 1
                    ? 0
                    : geo.size.width * CGFloat(index) / CGFloat(values.count - 1)
                let ratio = min(1, max(0, value / peak))
                let y = geo.size.height - (geo.size.height - 2) * ratio
                return CGPoint(x: x, y: y)
            }

            if points.count > 1 {
                let line = Path { path in
                    path.move(to: points[0])
                    for point in points.dropFirst() { path.addLine(to: point) }
                }

                line
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

                Path { path in
                    guard let first = points.first, let last = points.last else { return }
                    path.move(to: CGPoint(x: first.x, y: geo.size.height))
                    path.addLine(to: first)
                    for point in points.dropFirst() { path.addLine(to: point) }
                    path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.28), tint.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            } else {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: geo.size.height - 1))
                    path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height - 1))
                }
                .stroke(tint.opacity(0.25), lineWidth: 1)
            }
        }
        .drawingGroup()
    }
}

/// One metric in the detail grid.
struct MetricCard: View {
    let title: String
    let value: String
    let symbol: String
    var caption: String?
    var tint: Color = Palette.steel
    var sparkline: [Double] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
                // Secondary, not the tint: cyan-on-white measured 1.9:1.
                Text(title)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .kerning(0.6)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.system(size: 23, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            if sparkline.count > 1 {
                Sparkline(values: sparkline, tint: tint)
                    .frame(height: 20)
            }

            if let caption {
                Text(caption)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .cardSurface(radius: 13)
    }
}

/// A live ring gauge for whole-Mac CPU and GPU.
struct RingMeter: View {
    let label: String
    let value: Double
    let tint: Color

    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.16), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(1, max(0, value / 100)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 19, height: 19)

            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .kerning(0.4)
                    .foregroundStyle(.secondary)
                Text("\(Int(value.rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
            }
        }
    }
}

/// Small caps section label.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .kerning(0.8)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
    }
}

/// A pill-shaped segmented control used for appearance and quick choices.
struct PillPicker<Value: Hashable>: View {
    let options: [Value]
    let title: (Value) -> String
    var symbol: ((Value) -> String)?
    @Binding var selection: Value

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let symbol {
                            Image(systemName: symbol(option))
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        }
                        Text(title(option))
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(selection == option ? .primary : .secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background {
                        if selection == option {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                                .matchedGeometryEffect(id: "pill", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 1))
    }
}

/// A labelled value in the details card.
struct DetailRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 86, alignment: .leading)

            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
    }
}
