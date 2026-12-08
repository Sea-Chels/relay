import RelayCore
import SwiftUI

/// One person's half of the screen: their language, and the whole conversation in that language.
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
            HStack {
                LanguagePicker(seat: seat, selection: language) { model.setLanguage($0, for: seat) }
                Spacer(minLength: Theme.Spacing.s)
                ReadAloudToggle(seat: seat)
            }
            DownloadBanner(language: language)
            transcript
            if seat == .near, let notice = model.notice {
                NoticeText(notice)
            }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Theme.Spacing.s) {
                    ForEach(lines) { line in
                        LineBubble(line: line, isOwn: line.seat == seat, prompts: prompts)
                            .id(line.id)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    ForEach(model.drafts.entries) { entry in
                        let speaker = model.seatLanguages.seat(for: entry.draft.language) ?? .near
                        DraftBubble(
                            draft: entry.draft, languages: [language], isOwn: speaker == seat,
                            accent: Theme.accent(speaker), prompts: prompts
                        )
                        .transition(.opacity)
                    }
                    if model.listener.state == .hearing && model.drafts.entries.isEmpty {
                        HearingIndicator(label: prompts.listening).id(Self.bottomID)
                    } else {
                        Color.clear.frame(height: 1).id(Self.bottomID)
                    }
                }
                .padding(.vertical, Theme.Spacing.s)
                .animation(Theme.Motion.settle, value: lines.count)
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .mask(
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08)],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .overlay {
                if lines.isEmpty && model.listener.state != .hearing {
                    Text(language.info.nativeName)
                        .font(Theme.Typography.watermark)
                        .foregroundStyle(Theme.accent(seat).opacity(Theme.Opacity.glow))
                        .accessibilityHidden(true)
                }
            }
            .onChange(of: lines.count) {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onChange(of: model.listener.state) {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onChange(of: model.drafts.entries) {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private static let bottomID = "transcript-bottom"
}

/// Shown in both halves while someone is speaking: neutral and centered, because which side the
/// words belong to is only decided once the sentence ends.
struct HearingIndicator: View {
    let label: String

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            HearingDots()
            Text(label)
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.muted)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.Palette.card, in: Capsule())
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// Three bouncing dots: someone is talking.
struct HearingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bouncing = false

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Theme.Palette.muted)
                    .frame(width: Theme.Size.hearingDot, height: Theme.Size.hearingDot)
                    .offset(y: bouncing && !reduceMotion ? -Theme.Size.hearingDot / 2 : 0)
                    .animation(Theme.Motion.dotBounce.delay(Double(index) * Theme.Motion.dotStagger), value: bouncing)
            }
        }
        .onAppear { bouncing = true }
        .accessibilityHidden(true)
    }
}

/// The seat's language as a dropdown: the selected language in the seat's colour, every option in its own script.
struct LanguagePicker: View {
    let seat: Seat
    let selection: LanguageID
    let onSelect: (LanguageID) -> Void

    var body: some View {
        Menu {
            Picker(seat == .near ? "Your language" : "Other person's language", selection: Binding(
                get: { selection }, set: { onSelect($0) }
            )) {
                ForEach(LanguageID.allCases) { option in
                    Text(option.info.nativeName == option.info.englishName
                         ? option.info.nativeName : "\(option.info.nativeName) · \(option.info.englishName)")
                        .tag(option)
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Text(selection.info.nativeName)
                Image(systemName: "chevron.down")
                    .font(Theme.Icon.disclosure)
            }
            .font(Theme.Typography.chip)
            .foregroundStyle(Theme.Palette.onAccent)
            .padding(.horizontal, Theme.Spacing.l)
            .touchTarget()
            .background(Theme.accent(seat), in: Capsule())
        }
        .accessibilityLabel(seat == .near ? "Your language" : "Other person's language")
        .accessibilityValue(selection.info.englishName)
    }
}

/// Reading aloud on or off for one seat: translations into its language are spoken as they arrive.
struct ReadAloudToggle: View {
    let seat: Seat
    @Environment(AppModel.self) private var model

    var body: some View {
        let on = model.settings.readAloud.contains(seat)
        RoundIconButton(
            symbol: on ? "speaker.wave.2.fill" : "speaker.slash",
            label: seat == .near ? "Read translations aloud to you" : "Read translations aloud to the other person",
            tint: on ? Theme.accent(seat) : Theme.Palette.muted
        ) {
            model.setReadAloud(!on, for: seat)
        }
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// Tells this seat's reader, in their own language, that their language still needs downloading.
struct DownloadBanner: View {
    let language: LanguageID
    @Environment(AppModel.self) private var model

    var body: some View {
        let report = model.readiness.report
        let missing = report.missingDownloads(for: language)
        if !missing.isEmpty {
            let prompts = language.info.prompts
            let unavailable = missing.contains { report.status(of: $0) == .unavailable }
            let working = missing.contains { report.status(of: $0).isWorking }
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: unavailable ? "xmark.octagon.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(unavailable ? Theme.Palette.danger : Theme.Palette.warning)
                    .font(Theme.Icon.status)
                Text(unavailable ? "\(language.info.englishName) isn't supported on this iPhone" : prompts.needsDownload)
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if working {
                    ProgressRing(progress: report.progress(of: missing), tint: Theme.Palette.warning)
                } else if !unavailable {
                    Button(prompts.download) { model.readiness.download(missing) }
                        .font(Theme.Typography.chip)
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.Palette.warning)
                        .touchTarget()
                }
            }
            .card()
            .accessibilityElement(children: .combine)
        }
    }
}

private struct LineBubble: View {
    let line: TranscriptLine
    let isOwn: Bool
    let prompts: SeatPrompts

    var body: some View {
        VStack(alignment: isOwn ? .trailing : .leading, spacing: Theme.Spacing.xs) {
            if let name = line.speakerName {
                SpeakerName(name: name, seat: line.seat, color: line.speakerColor)
            }
            Text(line.text)
                .font(Theme.Typography.transcript)
                .foregroundStyle(Theme.Palette.ink)
                .opacity(isSettled ? 1 : Theme.Opacity.secondaryText)
            if let status {
                Text(status)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.muted)
            }
            if line.mayBeMisheard {
                MisheardMarker(id: line.id, seat: line.seat, prompts: prompts)
            }
        }
        .bubble(isOwn: isOwn, accent: Theme.accent(line.seat, person: line.speakerColor))
        .padding(isOwn ? .leading : .trailing, Theme.Spacing.xl * 2)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
        .modifier(MessageActions(id: line.id, seat: line.seat, copyText: line.text))
    }

    private var isSettled: Bool {
        switch line.kind {
        case .original, .translated: true
        case .pending, .failed: false
        }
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
