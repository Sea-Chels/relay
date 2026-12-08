import RelayCore
import SwiftUI

/// The welcome screen's picture of Relay: a phone lying between two people, the other person's half
/// upside down, each saying hello in the language picked for them. It follows the pickers as they change.
struct FaceToFacePreview: View {
    let languages: SeatLanguages

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            greeting(.far)
                .rotationEffect(.degrees(180))
                .frame(maxWidth: .infinity, alignment: .trailing)
            HStack(spacing: Theme.Spacing.s) {
                divider
                Image(systemName: "mic.fill")
                    .font(Theme.Icon.inline)
                    .foregroundStyle(Theme.Palette.onAccent)
                    .frame(width: Theme.Size.micOrb, height: Theme.Size.micOrb)
                    .background(Theme.Palette.primary, in: Circle())
                divider
            }
            greeting(.near)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.l)
        .background(Theme.Palette.canvas, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .animation(Theme.Motion.settle, value: languages)
        .accessibilityHidden(true)
    }

    private func greeting(_ seat: Seat) -> some View {
        Text(languages[seat].info.prompts.greeting)
            .font(Theme.Typography.transcript)
            .foregroundStyle(Theme.Palette.ink)
            .bubble(isOwn: true, accent: Theme.accent(seat))
            .id(languages[seat])
            .transition(.opacity)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.Palette.ink.opacity(Theme.Opacity.hairline))
            .frame(height: 1)
    }
}
