import RelayCore
import SwiftUI

/// One message with its original and its translations, on its speaker's side. Used by the one-chat
/// layout and by History. `awaiting` lists languages a translation is still expected in; each shows
/// "translating" or "couldn't translate" in that language until it lands.
struct MessageCard: View {
    let utterance: Utterance
    /// See `Conversation.speakerTags`.
    var speakerTag: Int?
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
            HStack(spacing: Theme.Spacing.s) {
                if let speakerTag {
                    SpeakerTag(number: speakerTag)
                }
                labelled(utterance.sourceLanguage, time: utterance.spokenAt)
            }
            Text(utterance.sourceText)
                .font(Theme.Typography.transcript)
                .foregroundStyle(Theme.Palette.ink)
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
        .bubble(isOwn: isNear, accent: Theme.accent(utterance.seat))
        .padding(isNear ? .leading : .trailing, Theme.Spacing.xl * 2)
        .frame(maxWidth: .infinity, alignment: isNear ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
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

/// Which voice said a message, as a person icon and number: readable in any language.
struct SpeakerTag: View {
    let number: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "person.fill")
            Text(number.formatted())
        }
        .font(Theme.Typography.caption.weight(.semibold))
        .foregroundStyle(Theme.Palette.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speaker \(number)")
    }
}
