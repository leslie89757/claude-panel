import SwiftUI

struct PaletteBadge: View {
    let palette: ThemePalette
    var size: CGFloat = 20

    var body: some View {
        HStack(spacing: -size * 0.22) {
            dot(
                fill: Color(nsColor: palette.content.light),
                inner: Color(nsColor: palette.accent.light),
                ring: Color.black.opacity(0.08)
            )
            dot(
                fill: Color(nsColor: palette.content.dark),
                inner: Color(nsColor: palette.accent.dark),
                ring: Color.white.opacity(0.14)
            )
        }
        .frame(width: size, height: size)
    }

    private func dot(fill: Color, inner: Color, ring: Color) -> some View {
        Circle()
            .fill(fill)
            .frame(width: size * 0.62, height: size * 0.62)
            .overlay(
                Circle()
                    .fill(inner)
                    .frame(width: size * 0.28, height: size * 0.28)
            )
            .overlay(
                Circle().stroke(ring, lineWidth: 0.5)
            )
    }
}

struct SidebarThemeControl: View {
    @Binding var presetID: String
    @Binding var appearanceMode: String
    var collapsed = false
    @State private var showing = false
    @State private var hovering = false

    private var current: ThemePalette { ThemePalette.preset(id: presetID) }

    private var appearanceLabel: String {
        switch appearanceMode {
        case "light": return "浅色"
        case "dark": return "深色"
        default: return "系统"
        }
    }

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            if collapsed {
                PaletteBadge(palette: current, size: 18)
                    .frame(width: 34, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(hovering ? Color.primary.opacity(0.05) : Color.clear)
                    )
                    .contentShape(Rectangle())
            } else {
                HStack(spacing: 7) {
                    PaletteBadge(palette: current, size: 16)
                    Text("主题 · \(current.name)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 2)
                    Text(appearanceLabel)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Image(systemName: "chevron.up")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hovering ? Color.primary.opacity(0.05) : Color.clear)
                )
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("主题与外观 · \(current.name) · \(appearanceLabel)")
        .accessibilityLabel("主题与外观 · \(current.name) · \(appearanceLabel)")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ThemePickerPanel(presetID: $presetID, appearanceMode: $appearanceMode)
                .tint(Theme.accent)
        }
    }
}

private struct ThemePickerPanel: View {
    @Binding var presetID: String
    @Binding var appearanceMode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("主题")
                    .font(Theme.displayFont(16))
                Spacer()
                Text("自动记住")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            Text("每套配色都带浅色与深色两版。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .padding(.bottom, 10)

            VStack(spacing: 2) {
                ForEach(ThemePalette.all) { palette in
                    presetRow(palette)
                }
            }

            Rectangle()
                .fill(Theme.separator)
                .frame(height: 1)
                .padding(.vertical, 10)

            HStack(spacing: 10) {
                Text("外观")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $appearanceMode) {
                    Text("系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 148)
            }
        }
        .padding(14)
        .frame(width: 280)
        .background(Theme.cardBackground)
    }

    private func presetRow(_ palette: ThemePalette) -> some View {
        let selected = presetID == palette.id
        return Button {
            presetID = palette.id
        } label: {
            HStack(spacing: 9) {
                PaletteBadge(palette: palette, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(palette.name)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                        .foregroundStyle(.primary)
                    Text(palette.tagline)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.10) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? Theme.accent.opacity(0.22) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
