import SwiftUI
import AppKit

struct ThemePalette: Identifiable {
    struct Pair {
        let light: NSColor
        let dark: NSColor
    }

    let id: String
    let name: String
    let tagline: String
    let accent: Pair
    let accentAlt: Pair
    let green: Pair
    let orange: Pair
    let content: Pair
    let card: Pair
    let sidebar: Pair
    let separator: Pair
    let console: Pair
    let consoleBorder: Pair
    let shadow: Pair
    let terminalBackground: NSColor
    let terminalForeground: NSColor
    let tints: [NSColor]

    static let all: [ThemePalette] = [studio, indigo, forest, mono, mist]

    static func preset(id: String) -> ThemePalette {
        all.first { $0.id == id } ?? studio
    }

    static let studio = ThemePalette(
        id: "studio",
        name: "暖纸陶土",
        tagline: "暖纸底 · 陶土色",
        accent: pair((0.74, 0.38, 0.25), (0.49, 0.61, 1.0)),
        accentAlt: pair((0.83, 0.48, 0.32), (0.62, 0.51, 0.98)),
        green: pair((0.38, 0.47, 0.35), (0.37, 0.88, 0.76)),
        orange: pair((0.79, 0.54, 0.24), (0.88, 0.64, 0.36)),
        content: pair((0.957, 0.937, 0.894), (0.055, 0.063, 0.078)),
        card: pair((1.0, 0.992, 0.973), (0.086, 0.102, 0.125)),
        sidebar: pair((0.976, 0.957, 0.918), (0.071, 0.082, 0.102)),
        separator: pairA((0.48, 0.42, 0.33, 0.18), (1, 1, 1, 0.10)),
        console: pair((0.165, 0.149, 0.129), (0.039, 0.047, 0.059)),
        consoleBorder: Pair(light: rgb(0.23, 0.20, 0.17), dark: rgb(1, 1, 1, 0.09)),
        shadow: pairA((0.28, 0.20, 0.11, 0.08), (0, 0, 0, 0.28)),
        terminalBackground: rgb(0.114, 0.102, 0.09),
        terminalForeground: rgb(0.93, 0.89, 0.83),
        tints: [
            rgb(0.75, 0.39, 0.25), rgb(0.38, 0.47, 0.35), rgb(0.71, 0.55, 0.30),
            rgb(0.45, 0.55, 0.64), rgb(0.58, 0.42, 0.52), rgb(0.35, 0.54, 0.52)
        ]
    )

    static let indigo = ThemePalette(
        id: "indigo",
        name: "冷调靛蓝",
        tagline: "冷灰白底 · 靛蓝强调",
        accent: pair((0.298, 0.357, 0.831), (0.541, 0.576, 1.0)),
        accentAlt: pair((0.427, 0.478, 0.910), (0.690, 0.651, 1.0)),
        green: pair((0.184, 0.561, 0.514), (0.373, 0.827, 0.769)),
        orange: pair((0.773, 0.541, 0.227), (0.890, 0.659, 0.369)),
        content: pair((0.957, 0.965, 0.976), (0.055, 0.063, 0.086)),
        card: pair((1.0, 1.0, 1.0), (0.082, 0.098, 0.137)),
        sidebar: pair((0.925, 0.937, 0.961), (0.067, 0.078, 0.110)),
        separator: pairA((0.23, 0.26, 0.33, 0.16), (1, 1, 1, 0.09)),
        console: pair((0.090, 0.102, 0.133), (0.031, 0.035, 0.051)),
        consoleBorder: Pair(light: rgb(0.165, 0.188, 0.251), dark: rgb(1, 1, 1, 0.08)),
        shadow: pairA((0.10, 0.13, 0.20, 0.08), (0, 0, 0, 0.30)),
        terminalBackground: rgb(0.067, 0.082, 0.118),
        terminalForeground: rgb(0.90, 0.92, 0.96),
        tints: [
            rgb(0.35, 0.43, 0.70), rgb(0.42, 0.52, 0.72), rgb(0.48, 0.42, 0.66),
            rgb(0.31, 0.55, 0.58), rgb(0.63, 0.40, 0.50), rgb(0.30, 0.36, 0.83)
        ]
    )

    static let forest = ThemePalette(
        id: "forest",
        name: "森绿石墨",
        tagline: "石灰色底 · 松绿强调",
        accent: pair((0.247, 0.420, 0.310), (0.435, 0.761, 0.545)),
        accentAlt: pair((0.420, 0.561, 0.369), (0.659, 0.871, 0.612)),
        green: pair((0.306, 0.478, 0.337), (0.561, 0.863, 0.620)),
        orange: pair((0.706, 0.412, 0.247), (0.839, 0.557, 0.373)),
        content: pair((0.949, 0.953, 0.933), (0.055, 0.075, 0.063)),
        card: pair((0.988, 0.988, 0.973), (0.086, 0.114, 0.094)),
        sidebar: pair((0.918, 0.929, 0.898), (0.067, 0.090, 0.075)),
        separator: pairA((0.29, 0.33, 0.27, 0.16), (1, 1, 1, 0.09)),
        console: pair((0.078, 0.098, 0.078), (0.027, 0.035, 0.027)),
        consoleBorder: Pair(light: rgb(0.165, 0.200, 0.165), dark: rgb(1, 1, 1, 0.08)),
        shadow: pairA((0.11, 0.15, 0.11, 0.08), (0, 0, 0, 0.30)),
        terminalBackground: rgb(0.063, 0.082, 0.067),
        terminalForeground: rgb(0.90, 0.93, 0.89),
        tints: [
            rgb(0.31, 0.48, 0.34), rgb(0.48, 0.55, 0.34), rgb(0.42, 0.56, 0.45),
            rgb(0.54, 0.48, 0.31), rgb(0.31, 0.42, 0.38), rgb(0.37, 0.50, 0.29)
        ]
    )

    static let mono = ThemePalette(
        id: "mono",
        name: "黑白朱砂",
        tagline: "中性黑白 · 朱砂强调",
        accent: pair((0.753, 0.224, 0.169), (0.878, 0.353, 0.290)),
        accentAlt: pair((0.651, 0.353, 0.306), (0.941, 0.549, 0.490)),
        green: pair((0.278, 0.478, 0.361), (0.498, 0.827, 0.639)),
        orange: pair((0.659, 0.471, 0.188), (0.875, 0.663, 0.361)),
        content: pair((0.961, 0.961, 0.953), (0.047, 0.047, 0.051)),
        card: pair((1.0, 1.0, 1.0), (0.086, 0.086, 0.090)),
        sidebar: pair((0.925, 0.925, 0.918), (0.067, 0.067, 0.070)),
        separator: pairA((0.23, 0.23, 0.22, 0.16), (1, 1, 1, 0.09)),
        console: pair((0.082, 0.082, 0.082), (0.024, 0.024, 0.024)),
        consoleBorder: Pair(light: rgb(0.173, 0.173, 0.173), dark: rgb(1, 1, 1, 0.08)),
        shadow: pairA((0.10, 0.10, 0.10, 0.08), (0, 0, 0, 0.30)),
        terminalBackground: rgb(0.075, 0.075, 0.075),
        terminalForeground: rgb(0.92, 0.92, 0.92),
        tints: [
            rgb(0.75, 0.22, 0.17), rgb(0.42, 0.42, 0.42), rgb(0.54, 0.35, 0.31),
            rgb(0.31, 0.31, 0.31), rgb(0.48, 0.42, 0.35), rgb(0.36, 0.36, 0.36)
        ]
    )

    static let mist = ThemePalette(
        id: "mist",
        name: "雾蓝钢青",
        tagline: "冷蓝灰底 · 钢蓝强调",
        accent: pair((0.180, 0.431, 0.651), (0.420, 0.659, 0.863)),
        accentAlt: pair((0.298, 0.561, 0.749), (0.612, 0.796, 0.937)),
        green: pair((0.184, 0.498, 0.431), (0.384, 0.816, 0.737)),
        orange: pair((0.773, 0.541, 0.227), (0.878, 0.663, 0.361)),
        content: pair((0.937, 0.953, 0.965), (0.047, 0.071, 0.094)),
        card: pair((1.0, 1.0, 1.0), (0.078, 0.110, 0.141)),
        sidebar: pair((0.902, 0.925, 0.945), (0.063, 0.090, 0.118)),
        separator: pairA((0.20, 0.28, 0.35, 0.16), (1, 1, 1, 0.09)),
        console: pair((0.071, 0.102, 0.125), (0.024, 0.035, 0.047)),
        consoleBorder: Pair(light: rgb(0.141, 0.196, 0.243), dark: rgb(1, 1, 1, 0.08)),
        shadow: pairA((0.07, 0.13, 0.18, 0.08), (0, 0, 0, 0.30)),
        terminalBackground: rgb(0.059, 0.086, 0.114),
        terminalForeground: rgb(0.90, 0.93, 0.96),
        tints: [
            rgb(0.18, 0.43, 0.65), rgb(0.31, 0.56, 0.65), rgb(0.36, 0.50, 0.63),
            rgb(0.25, 0.48, 0.45), rgb(0.42, 0.50, 0.65), rgb(0.29, 0.44, 0.54)
        ]
    )

    private static func pair(
        _ light: (Double, Double, Double),
        _ dark: (Double, Double, Double)
    ) -> Pair {
        Pair(
            light: rgb(light.0, light.1, light.2),
            dark: rgb(dark.0, dark.1, dark.2)
        )
    }

    private static func pairA(
        _ light: (Double, Double, Double, Double),
        _ dark: (Double, Double, Double, Double)
    ) -> Pair {
        Pair(
            light: rgb(light.0, light.1, light.2, light.3),
            dark: rgb(dark.0, dark.1, dark.2, dark.3)
        )
    }

    private static func rgb(
        _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1
    ) -> NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
    }
}

enum Theme {
    static let presetKey = "themePreset"

    static var preset: ThemePalette {
        ThemePalette.preset(id: UserDefaults.standard.string(forKey: presetKey) ?? ThemePalette.studio.id)
    }

    static var accent: Color { dynamic(preset.accent) }
    static var accentAlt: Color { dynamic(preset.accentAlt) }
    static var accentSoft: Color { accent.opacity(0.12) }
    static var green: Color { dynamic(preset.green) }
    static var orange: Color { dynamic(preset.orange) }

    static let sidebarWidth: CGFloat = 260
    static let sidebarCollapsedWidth: CGFloat = 64
    static let cardRadius: CGFloat = 14
    static let rowRadius: CGFloat = 10
    static let radiusSmall: CGFloat = 9
    static let radiusLarge: CGFloat = 14
    static let radiusXL: CGFloat = 18
    static let readingWidth: CGFloat = 800

    static var contentBackground: Color { dynamic(preset.content) }
    static var cardBackground: Color { dynamic(preset.card) }
    static var separator: Color { dynamic(preset.separator) }
    static var subtleFill: Color { Color.primary.opacity(0.045) }
    static var sidebarBackground: Color { dynamic(preset.sidebar) }
    static var consoleBackground: Color { dynamic(preset.console) }
    static var consoleBorder: Color { dynamic(preset.consoleBorder) }
    static var cardShadow: Color { dynamic(preset.shadow) }
    static var terminalBackground: NSColor { preset.terminalBackground }
    static var terminalForeground: NSColor { preset.terminalForeground }

    static var projectTints: [Color] { preset.tints.map { Color(nsColor: $0) } }

    static func displayFont(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    static func monoFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    private static func dynamic(_ pair: ThemePalette.Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? pair.dark : pair.light
        })
    }
}

struct AppMark: View {
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Theme.accent, Theme.accentAlt],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Text("✳")
                    .font(.system(size: size * 0.58, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(y: -size * 0.015)
            )
            .shadow(color: Theme.accent.opacity(0.30), radius: size * 0.18, y: size * 0.05)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.displayFont(21))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
        .background(Theme.contentBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.separator).frame(height: 1)
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Rectangle().fill(Theme.separator).frame(height: 1)

            content
                .padding(12)
        }
        .background(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .stroke(Theme.separator, lineWidth: 1)
        )
        .shadow(color: Theme.cardShadow, radius: 10, y: 3)
    }
}

struct Badge: View {
    let text: String
    var color: Color = .secondary
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon).font(.system(size: 8, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .foregroundStyle(color)
        .background(color.opacity(0.12), in: Capsule())
    }
}

struct HeaderIconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering && isEnabled ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering && isEnabled ? Color.primary.opacity(0.07) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

struct LayoutToggleButton: View {
    let systemName: String
    let active: Bool
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(active ? Theme.accent : Color.secondary)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            active
                                ? Theme.accent.opacity(0.12)
                                : (hovering ? Color.primary.opacity(0.06) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(active ? Theme.accent.opacity(0.25) : Color.clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonFace(configuration: configuration)
    }
}

private struct PrimaryButtonFace: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    .fill(
                        Theme.accent.opacity(
                            isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.38
                        )
                    )
            )
            .shadow(color: Theme.accent.opacity(isEnabled ? 0.22 : 0), radius: 5, y: 2)
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietButtonFace(configuration: configuration)
    }
}

struct LinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.accent)
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

private struct QuietButtonFace: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary.opacity(0.7))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    .fill(
                        Color.primary.opacity(
                            isEnabled ? (configuration.isPressed ? 0.12 : 0.045) : 0.025
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    .stroke(Theme.separator, lineWidth: 1)
            )
    }
}

struct LabeledField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                        .stroke(Theme.separator, lineWidth: 1)
                )
        }
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.accent.opacity(0.55))
                .frame(width: 56, height: 56)
                .background(Theme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }
}

struct ActionTile: View {
    let title: String
    let icon: String
    var tint: Color = Theme.accent
    var subtitle: String? = nil
    var actionText: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                if let actionText {
                    Text(actionText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(tint)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.045) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.separator, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

func projectTint(_ path: String) -> Color {
    let palette = Theme.projectTints
    var hash = 5381
    for byte in path.utf8 {
        hash = ((hash << 5) &+ hash) &+ Int(byte)
    }
    return palette[abs(hash) % palette.count]
}
