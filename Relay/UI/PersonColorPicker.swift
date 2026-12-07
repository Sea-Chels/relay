import RelayCore
import SwiftUI

/// Settings' choice of the owner's color in shared conversations (see `PersonColor`).
struct PersonColorPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Your color").font(Theme.Typography.status).foregroundStyle(Theme.Palette.ink)
            HStack(spacing: Theme.Spacing.s) {
                ForEach(PersonColor.allCases) { color in
                    let isSelected = color == model.settings.personColor
                    Button {
                        model.setPersonColor(color)
                        Announcer.say("Your color is \(color.label)")
                    } label: {
                        Circle()
                            .fill(Theme.Palette.person(color))
                            .overlay {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(Theme.Icon.disclosure)
                                        .foregroundStyle(Theme.Palette.onAccent)
                                }
                            }
                            .padding(Theme.Spacing.xs)
                            .overlay(Circle().strokeBorder(Theme.Palette.ink, lineWidth: isSelected ? Theme.Size.ringLine : 0))
                            .frame(width: Theme.Size.swatch, height: Theme.Size.swatch)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(color.label)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            Text("Your name shows in it on every phone in a shared conversation.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.Palette.muted)
        }
    }
}
