import RelayCore
import SwiftUI

/// Edits messages whose seat is in `seats` (see `Correction.editableSeats`).
struct MessageEditor {
    let seats: Set<Seat>
    let open: (UUID) -> Void

    /// Opens the message for editing; nil when this phone may not correct it.
    func edit(_ id: UUID, seat: Seat) -> (() -> Void)? {
        guard seats.contains(seat) else { return nil }
        return { open(id) }
    }
}

extension EnvironmentValues {
    /// Opens a message as a "Show them" card; nil where messages can't be shown that way (History, or
    /// while linked to other phones).
    @Entry var showMessage: ((UUID) -> Void)?
    /// Nil where messages can't be edited (History).
    @Entry var messageEditor: MessageEditor?
}

/// What a message does when touched, where it's available: a tap shows it as a "Show them" card, and a
/// long press offers Copy (see `PrivateClipboard`), plus Edit on one this phone may correct.
struct MessageActions: ViewModifier {
    let id: UUID
    let seat: Seat
    /// What Copy puts on the clipboard. Messages have no text selection: its Copy can't be kept to this phone.
    let copyText: String
    @Environment(\.showMessage) private var showMessage
    @Environment(\.messageEditor) private var editor

    func body(content: Content) -> some View {
        content
            .modifier(ShowMenu(show: showMessage.map { show in { show(id) } }))
            .modifier(MessageMenu(edit: editor?.edit(id, seat: seat), copyText: copyText))
    }
}

private struct ShowMenu: ViewModifier {
    let show: (() -> Void)?

    func body(content: Content) -> some View {
        if let show {
            content
                .onTapGesture(perform: show)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows it full screen, to turn toward the other person")
        } else {
            content
        }
    }
}

private struct MessageMenu: ViewModifier {
    let edit: (() -> Void)?
    let copyText: String

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let edit {
                    Button("Edit", systemImage: "pencil", action: edit)
                }
                Button("Copy", systemImage: "doc.on.doc") { PrivateClipboard.copy(copyText) }
            }
            .accessibilityAction(named: "Copy") { PrivateClipboard.copy(copyText) }
            .modifier(EditAction(edit: edit))
    }
}

private struct EditAction: ViewModifier {
    let edit: (() -> Void)?

    func body(content: Content) -> some View {
        if let edit {
            content.accessibilityAction(named: "Edit", edit)
        } else {
            content
        }
    }
}
