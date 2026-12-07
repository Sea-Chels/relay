import SwiftUI

/// A round icon button on a card-coloured disc: the conversation screen's side buttons and the
/// read-aloud toggles. `tint` colours the icon when it shows something switched on.
struct RoundIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = Theme.Palette.muted
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.Icon.toolbar)
                .foregroundStyle(tint)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .background(Theme.Palette.card, in: Circle())
        }
        .accessibilityLabel(label)
    }
}
