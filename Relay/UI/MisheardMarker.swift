import RelayCore
import SwiftUI

/// "May be misheard" in the reader's language (see `Misheard`). On a message this phone may correct, it's
/// a button that opens Edit.
struct MisheardMarker: View {
    let id: UUID
    let seat: Seat
    let text: String
    @Environment(\.messageEditor) private var editor

    var body: some View {
        if let edit = editor?.edit(id, seat: seat) {
            Button(action: edit) { label(icon: "pencil") }
                .buttonStyle(.plain)
                .touchTarget()
                .accessibilityHint("Opens it for editing")
        } else {
            label(icon: "questionmark.circle")
        }
    }

    private func label(icon: String) -> some View {
        Label {
            Text(text).foregroundStyle(Theme.Palette.muted)
        } icon: {
            Image(systemName: icon).foregroundStyle(Theme.Palette.warning)
        }
        .font(Theme.Typography.caption)
    }
}
