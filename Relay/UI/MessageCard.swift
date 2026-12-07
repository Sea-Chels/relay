import RelayCore
import SwiftUI

/// One message with its original and its translations, on its speaker's side. Used by the one-chat
/// layout and by History. `awaiting` lists languages a translation is still expected in; each shows
/// "translating" or "couldn't translate" in that language until it lands.
struct MessageCard: View {
    let utterance: Utterance
    /// Shown above the message when the conversation shows names (see `Conversation.showsSpeakerNames`).
    var speakerName: String?
    var awaiting: [LanguageID] = []
    var failed: Set<LanguageID> = []

    private var isNear: Bool { utterance.seat == .near }
    private var translations: [(language: LanguageID, result: TranslationResult)] {
        utterance.translations
            .map { (language: $0.key, result: $0.value) }
            .sorted { $0.language.rawValue < $1.language.rawValue }
    }
    private var missing: [LanguageID] {
        awaiting.filter { $0 != utterance.sourceLanguage && utterance.translations[$0] == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            if let speakerName {
                SpeakerName(name: speakerName, seat: utterance.seat, color: utterance.speakerColor)
            }
            labelled(utterance.sourceLanguage, time: utterance.spokenAt)
            Text(utterance.sourceText)
                .font(Theme.Typography.transcript)
                .foregroundStyle(Theme.Palette.ink)
            if utterance.mayBeMisheard {
                MisheardMarker(id: utterance.id, seat: utterance.seat, prompts: utterance.sourceLanguage.info.prompts)
            }
            ForEach(translations, id: \.language) { translation in
                divider
                labelled(translation.language, time: nil)
                Text(translation.result.text)
                    .font(Theme.Typography.transcript)
                    .foregroundStyle(Theme.Palette.ink.opacity(Theme.Opacity.secondaryText))
            }
            ForEach(missing, id: \.self) { language in
                divider
                labelled(language, time: nil)
                let prompts = language.info.prompts
                Text(failed.contains(language) ? prompts.couldNotTranslate : prompts.translating)
                    .font(Theme.Typography.status)
                    .foregroundStyle(failed.contains(language) ? Theme.Palette.danger : Theme.Palette.muted)
            }
        }
        .bubble(isOwn: isNear, accent: Theme.accent(utterance.seat, person: speakerName == nil ? nil : utterance.speakerColor))
        .padding(isNear ? .leading : .trailing, Theme.Spacing.xl * 2)
        .frame(maxWidth: .infinity, alignment: isNear ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
        .modifier(MessageActions(id: utterance.id, seat: utterance.seat, copyText: utterance.sourceText))
    }

    private var divider: some View {
        Theme.Palette.ink.opacity(Theme.Opacity.hairline).frame(height: 1)
    }

    private func labelled(_ language: LanguageID, time: Date?) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(language.info.nativeName)
            if let time {
                Text("· \(time.formatted(date: .omitted, time: .shortened))")
            }
        }
        .font(Theme.Typography.caption)
        .foregroundStyle(Theme.Palette.muted)
    }
}

/// Who said a message, in their own color or their seat's.
struct SpeakerName: View {
    let name: String
    let seat: Seat
    let color: PersonColor?

    var body: some View {
        Text(name)
            .font(Theme.Typography.speaker)
            .foregroundStyle(Theme.accent(seat, person: color))
            .accessibilityLabel("From \(name)")
    }
}
