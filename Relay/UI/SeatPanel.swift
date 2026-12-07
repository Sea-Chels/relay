import RelayCore
import SwiftUI

/// One person's half of the screen: their language, the conversation in that language, and their talk button.
struct SeatPanel: View {
    let seat: Seat
    @Environment(AppModel.self) private var model

    private var language: LanguageID { model.seatLanguages[seat] }
    private var prompts: SeatPrompts { language.info.prompts }
    private var lines: [TranscriptLine] {
        model.conversation.transcript(for: language, failed: model.failedTranslations)
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            Picker("Language", selection: Binding(get: { language }, set: { model.setLanguage($0, for: seat) })) {
                ForEach(LanguageID.allCases) { option in
                    Text(option.info.nativeName).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("\(seat == .near ? "Your" : "Other person's") language")

            transcript

            if let notice = model.notice, notice.seat == seat {
                Text(notice.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            TalkButton(
                seat: seat, language: language, talk: model.talk,
                onPress: { model.pressBegan(seat) },
                onRelease: { model.pressEnded(seat, heldFor: $0) },
                onToggle: { model.toggleTalking(seat) }
            )
        }
        .padding(Theme.Spacing.l)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Theme.Spacing.s) {
                    ForEach(lines) { line in
                        LineBubble(line: line, isOwn: line.seat == seat, accent: Theme.accent(line.seat), prompts: prompts)
                            .id(line.id)
                    }
                    liveCaption
                        .id(Self.liveCaptionID)
                }
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: lines.count) {
                proxy.scrollTo(Self.liveCaptionID, anchor: .bottom)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private static let liveCaptionID = "live-caption"

    @ViewBuilder
    private var liveCaption: some View {
        if let speaker = model.talk.activeSeat {
            let text = speaker == seat && !model.liveText.isEmpty ? model.liveText : prompts.listening
            Text(text)
                .foregroundStyle(.secondary)
                .bubble(isOwn: speaker == seat, accent: Theme.accent(speaker))
                .frame(maxWidth: .infinity, alignment: speaker == seat ? .trailing : .leading)
                .accessibilityLabel(speaker == seat ? "Live caption: \(text)" : text)
        }
    }
}

private struct LineBubble: View {
    let line: TranscriptLine
    let isOwn: Bool
    let accent: Color
    let prompts: SeatPrompts

    var body: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: Theme.Spacing.xs) {
            Text(line.text)
                .font(.title3)
                .opacity(isTranslated || line.kind == .original ? 1 : Theme.Opacity.secondaryText)
            if let status {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .bubble(isOwn: isOwn, accent: accent)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
    }

    private var isTranslated: Bool {
        if case .translated = line.kind { return true }
        return false
    }

    private var status: String? {
        switch line.kind {
        case .original, .translated(.draft): nil
        case .translated(.refined): "✓"
        case .pending: prompts.translating
        case .failed: prompts.couldNotTranslate
        }
    }
}
