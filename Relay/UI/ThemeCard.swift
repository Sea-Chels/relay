import RelayCore
import SwiftUI

/// Settings' color theme choice: one swatch per theme, drawn in that theme's own colors.
struct ThemeCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Colors").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                ForEach(ColorTheme.allCases) { theme in
                    ThemeSwatch(theme: theme, isSelected: theme == model.settings.colorTheme) {
                        model.settingsStore.setColorTheme(theme)
                        Announcer.say("\(theme.label) colors")
                    }
                }
            }
            Text("Every theme keeps text easy to read; high contrast goes further.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
        }
        .card()
    }
}

private struct ThemeSwatch: View {
    let theme: ColorTheme
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: Theme.Spacing.xs) {
                ZStack {
                    Circle().fill(Theme.Palette.canvas)
                    // The two seats' colors, as the conversation shows them.
                    Circle()
                        .fill(LinearGradient(
                            stops: [.init(color: Theme.Palette.primary, location: 0.5),
                                    .init(color: Theme.Palette.partner, location: 0.5)],
                            startPoint: .bottomLeading, endPoint: .topTrailing
                        ))
                        .padding(Theme.Spacing.xs)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(Theme.Icon.disclosure)
                            .foregroundStyle(Theme.Palette.onAccent)
                    }
                }
                .frame(width: Theme.Size.swatch, height: Theme.Size.swatch)
                // Drawn in the swatch's own theme, so each previews itself.
                .environment(\.colorTheme, theme)
                .overlay(
                    Circle().strokeBorder(isSelected ? Theme.Palette.ink : Theme.Palette.muted.opacity(Theme.Opacity.glow),
                                          lineWidth: isSelected ? Theme.Size.ringLine : 1)
                )
                Text(theme.label)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(isSelected ? Theme.Palette.ink : Theme.Palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(theme.label) colors")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
