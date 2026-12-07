import RelayCore
import SwiftUI

extension EnvironmentValues {
    /// Opens a message as a "Show them" card; nil where messages can't be shown that way (History, or
    /// while linked to other phones).
    @Entry var showMessage: ((UUID) -> Void)?
}

/// Makes a message open as a "Show them" card when tapped, where that's available.
struct ShowsFullScreen: ViewModifier {
    let id: UUID
    @Environment(\.showMessage) private var showMessage

    func body(content: Content) -> some View {
        if let showMessage {
            content
                .onTapGesture { showMessage(id) }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows it full screen, to turn toward the other person")
        } else {
            content
        }
    }
}

/// One message full screen in large type, in the language of whoever didn't say it (see `ShowThem`),
/// to turn the phone toward them. Follows the message live, so a translation still coming fills in.
struct ShowThemCard: View {
    let line: TranscriptLine
    let language: LanguageID
    let onClose: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var textSize = Theme.Size.showThemText

    private var prompts: SeatPrompts { language.info.prompts }
    private var status: String? {
        switch line.kind {
        case .original, .translated: nil
        case .pending: prompts.translating
        case .failed: prompts.couldNotTranslate
        }
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.l) {
            Text(language.info.nativeName)
                .font(Theme.Typography.chip)
                .foregroundStyle(.white)
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s)
                .background(Theme.accent(line.seat.opposite), in: Capsule())
            ViewThatFits(in: .vertical) {
                message
                ScrollView { message }
            }
            .frame(maxHeight: .infinity)
            if let status {
                Text(status)
                    .font(Theme.Typography.status)
                    .foregroundStyle(Theme.Palette.muted)
            }
            Text("Tap anywhere to close")
                .font(Theme.Typography.caption)
                .foregroundStyle(Theme.Palette.muted)
                .accessibilityHidden(true)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.canvas.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture(perform: onClose)
        .overlay(alignment: .topTrailing) {
            RoundIconButton(symbol: "xmark", label: "Close", action: onClose)
                .padding(Theme.Spacing.l)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onClose)
        // Someone reading at arm's length shouldn't have the screen dim on them.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var message: some View {
        Text(line.text)
            .font(.system(size: textSize, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.Palette.ink)
            .opacity(status == nil ? 1 : Theme.Opacity.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}
