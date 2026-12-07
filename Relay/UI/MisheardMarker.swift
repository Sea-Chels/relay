import RelayCore
import SwiftUI

/// "May be misheard" in the reader's language (see `Misheard`). On a message this phone may correct, the
/// whole chip is a button that opens Edit, with a "Fix" end to say so.
struct MisheardMarker: View {
    let id: UUID
    let seat: Seat
    let prompts: SeatPrompts
    @Environment(\.messageEditor) private var editor

    var body: some View {
        if let edit = editor?.edit(id, seat: seat) {
            Button(action: edit) { chip(fix: true) }
                .buttonStyle(.plain)
                .touchTarget()
                .accessibilityLabel(prompts.mayBeMisheard)
                .accessibilityHint("Opens it for editing")
        } else {
            chip(fix: false)
        }
    }

    private func chip(fix: Bool) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "exclamationmark.bubble.fill")
                .foregroundStyle(Theme.Palette.warning)
            Text(prompts.mayBeMisheard)
                .foregroundStyle(Theme.Palette.ink)
            if fix {
                Label(prompts.fix, systemImage: "pencil")
                    .font(Theme.Typography.chip)
                    .foregroundStyle(Theme.Palette.onAccent)
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(Theme.Palette.primary, in: Capsule())
            }
        }
        .font(Theme.Typography.status)
        .padding(.trailing, fix ? 0 : Theme.Spacing.s)
        .padding(.vertical, fix ? 0 : Theme.Spacing.xs)
        .warningChip()
    }
}
