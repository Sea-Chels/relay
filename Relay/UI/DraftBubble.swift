import RelayCore
import SwiftUI

/// A sentence still being spoken, as heard so far: dimmed and with the hearing dots, so it reads as not
/// final. Words ease in as the recognizer revises them; the finished message takes its place.
struct DraftBubble: View {
    let draft: LiveDraft
    /// Shown in order: the first is the bubble's main text, any others sit below it smaller.
    let languages: [LanguageID]
    let isOwn: Bool
    let accent: Color
    let prompts: SeatPrompts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: Theme.Spacing.xs) {
            ForEach(Array(languages.enumerated()), id: \.element) { index, language in
                Text(draft.text(in: language) ?? prompts.translating)
                    .font(index == 0 ? Theme.Typography.transcript : Theme.Typography.status)
                    .foregroundStyle(index == 0 ? Theme.Palette.ink : Theme.Palette.muted)
                    .multilineTextAlignment(isOwn ? .trailing : .leading)
                    .contentTransition(.opacity)
            }
            HearingDots()
        }
        .opacity(Theme.Opacity.secondaryText)
        .bubble(isOwn: isOwn, accent: accent)
        .padding(isOwn ? .leading : .trailing, Theme.Spacing.xl * 2)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .animation(reduceMotion ? nil : Theme.Motion.draft, value: draft)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(prompts.listening)
        .accessibilityValue(languages.first.flatMap { draft.text(in: $0) } ?? "")
    }
}
