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
            LanguageChips(seat: seat, selection: language) { model.setLanguage($0, for: seat) }
            DownloadBanner(language: language)
            transcript
            if seat == .near, let notice = model.notice {
                Text(notice)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                    if model.listener.state == .hearing {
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
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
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
        }
        .frame(maxHeight: .infinity)
    }

    private static let bottomID = "transcript-bottom"
}

/// Shown in both halves while someone is speaking: neutral and centered, because which side the
/// words belong to is only decided once the sentence ends.
private struct HearingIndicator: View {
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bouncing = false

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Theme.Palette.muted)
                        .frame(width: Theme.Size.hearingDot, height: Theme.Size.hearingDot)
                        .offset(y: bouncing && !reduceMotion ? -Theme.Size.hearingDot / 2 : 0)
                        .animation(Theme.Motion.dotBounce.delay(Double(index) * Theme.Motion.dotStagger), value: bouncing)
                }
            }
            Text(label)
                .font(Theme.Typography.status)
                .foregroundStyle(Theme.Palette.muted)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.Palette.card, in: Capsule())
        .frame(maxWidth: .infinity)
        .onAppear { bouncing = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

private struct LanguageChips: View {
    let seat: Seat
    let selection: LanguageID
    let onSelect: (LanguageID) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(LanguageID.allCases) { option in
                    let selected = option == selection
                    Button {
                        onSelect(option)
                    } label: {
                        Text(option.info.nativeName)
                            .font(Theme.Typography.chip)
                            .foregroundStyle(selected ? .white : Theme.Palette.ink)
                            .padding(.horizontal, Theme.Spacing.l)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .background(
                                selected ? AnyShapeStyle(Theme.accent(seat)) : AnyShapeStyle(Theme.Palette.card),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.info.englishName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(seat == .near ? "Your language" : "Other person's language")
    }
}

/// Tells this seat's reader, in their own language, that their language still needs downloading.
private struct DownloadBanner: View {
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
                    .font(.title2)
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
                        .frame(minHeight: Theme.Size.minTouchTarget)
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
            Text(line.text)
                .font(Theme.Typography.transcript)
                .foregroundStyle(Theme.Palette.ink)
                .opacity(isSettled ? 1 : Theme.Opacity.secondaryText)
            if let status {
                Text(status)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .bubble(isOwn: isOwn, accent: Theme.accent(line.seat))
        .padding(isOwn ? .leading : .trailing, Theme.Spacing.xl * 2)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .textSelection(.enabled)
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
