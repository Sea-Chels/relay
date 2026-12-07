import RelayCore
import SwiftUI

/// The conversation screen in the chosen layout: a split screen (the far seat upside down when face to
/// face) or one chat. One mic orb starts and stops open-mic listening for both people.
struct ConversationView: View {
    let onOpenSettings: () -> Void
    @Environment(AppModel.self) private var model
    @State private var confirmingReset = false
    @State private var showingHistory = false
    @State private var showingShare = false
    /// The message on the "Show them" card, if one is up.
    @State private var shownMessage: UUID?
    /// The message being corrected, if the edit sheet is up.
    @State private var editing: EditedMessage?

    /// Nil when there's no other mic to switch to.
    private var switchMic: (() -> Void)? {
        let listener = model.listener
        guard listener.micOptions.count > 1 else { return nil }
        return { listener.switchMic() }
    }

    /// Linked phones always use one chat: each phone is its owner's, so there's no one across the table.
    private var isSingleChat: Bool {
        model.settings.layout == .singleChat || model.link.isLinked
    }

    var body: some View {
        VStack(spacing: 0) {
            if isSingleChat {
                SingleChatView()
                controlBar
            } else {
                SeatPanel(seat: .far)
                    .rotationEffect(.degrees(model.settings.layout == .faceToFace ? 180 : 0))
                controlBar
                SeatPanel(seat: .near)
            }
        }
        .accessibilityHidden(shownCard != nil)
        .environment(\.showMessage, model.link.isLinked ? nil : { shownMessage = $0 })
        .environment(\.messageEditor, MessageEditor(seats: Correction.editableSeats(linked: model.link.isLinked)) { id in
            editing = model.conversation.utterances.first { $0.id == id }.map(EditedMessage.init)
        })
        .sheet(item: $editing) { message in
            EditMessageSheet(original: message.text, language: message.language) { text in
                model.correct(message.id, to: text)
                editing = nil
            } onCancel: {
                editing = nil
            }
        }
        .overlay {
            if let (line, language) = shownCard {
                ShowThemCard(line: line, language: language) { shownMessage = nil }
                    .transition(.opacity)
            }
        }
        .onChange(of: model.link.isLinked) { shownMessage = nil }
        .animation(Theme.Motion.settle, value: shownMessage)
        .animation(Theme.Motion.settle, value: isSingleChat)
        #if DEBUG
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-debugShowShare") { showingShare = true } }
        // `-debugShowCard` / `-debugShowEdit`: the newest message opens as a "Show them" card / for editing.
        .onChange(of: model.conversation.utterances.count, initial: true) {
            let arguments = ProcessInfo.processInfo.arguments
            guard let newest = model.conversation.utterances.last else { return }
            if arguments.contains("-debugShowCard") { shownMessage = newest.id }
            if arguments.contains("-debugShowEdit") { editing = EditedMessage(newest) }
        }
        #endif
        .onChange(of: model.joinLinks.code, initial: true) { _, code in
            if code != nil { showingShare = true }
        }
        .animation(Theme.Motion.settle, value: model.settings.layout)
        .background(Theme.Palette.canvas.ignoresSafeArea())
    }

    /// Gone when the message was cleared or phones linked while the card was up.
    private var shownCard: (TranscriptLine, LanguageID)? {
        guard let id = shownMessage,
              let speaker = model.conversation.utterances.first(where: { $0.id == id })?.seat,
              let language = ShowThem.language(for: speaker, seats: model.seatLanguages, linked: model.link.isLinked),
              let line = model.conversation.line(for: id, reader: language, failed: model.failedTranslations)
        else { return nil }
        return (line, language)
    }

    /// The orb sits in the bar's layout, not over it, so the bar grows to fit the orb, its glow and
    /// caption, and the dividers stay clear of them.
    private var controlBar: some View {
        ZStack(alignment: .top) {
            sideButtons
                .frame(height: Theme.Size.micGlow)
            MicOrb(
                state: model.listener.state, enabled: model.canListen, languages: model.activeLanguages,
                toggle: model.toggleListening, hold: model.holdToTalk, micInUse: model.listener.micInUse,
                switchMic: switchMic
            )
        }
        .sheet(isPresented: $showingHistory) {
            HistoryView { showingHistory = false }
                .environment(model)
        }
        .sheet(isPresented: $showingShare, onDismiss: model.joinLinks.forget) {
            ShareView { showingShare = false }
                .environment(model)
        }
        // With the sharing screen closed, a request that arrived just before still needs an answer.
        .safeAreaInset(edge: .top, spacing: 0) {
            if !showingShare, let request = model.link.requests.first {
                JoinRequestRow(person: request)
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.bottom, Theme.Spacing.s)
            }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.xs)
        .overlay(alignment: .top) { Theme.Palette.ink.opacity(Theme.Opacity.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) {
            if !isSingleChat {
                Theme.Palette.ink.opacity(Theme.Opacity.hairline).frame(height: 1)
            }
        }
    }

    private var sideButtons: some View {
        HStack(spacing: Theme.Spacing.s) {
            RoundIconButton(symbol: "arrow.counterclockwise", label: "New or clear conversation") { confirmingReset = true }
                // Starting over mid-share would split this phone from the others; stop sharing first.
                .disabled(model.conversation.utterances.isEmpty || model.link.role != .alone)
                .confirmationDialog("Start over?", isPresented: $confirmingReset, titleVisibility: .visible) {
                    Button("New conversation") { Task { await model.startNewConversation() } }
                    Button("Delete this conversation", role: .destructive) { Task { await model.clearConversation() } }
                } message: {
                    Text("A new conversation keeps this one in History. Deleting removes it from this phone for good.")
                }
            RoundIconButton(symbol: "clock.arrow.circlepath", label: "History") { showingHistory = true }
            Spacer()
            RoundIconButton(
                symbol: model.link.role == .alone ? "person.2" : "person.2.fill",
                label: model.link.role == .alone ? "Share with other phones" : "Shared conversation"
            ) { showingShare = true }
            RoundIconButton(symbol: "gearshape", label: "Settings", action: onOpenSettings)
        }
    }
}

private struct EditedMessage: Identifiable {
    let id: UUID
    let text: String
    let language: LanguageID

    init(_ utterance: Utterance) {
        id = utterance.id
        text = utterance.sourceText
        language = utterance.sourceLanguage
    }
}
