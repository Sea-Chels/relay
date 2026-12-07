import RelayCore
import SwiftUI

/// Hold to talk (release to send), or tap once to latch and tap again to send.
struct TalkButton: View {
    let seat: Seat
    let language: LanguageID
    let talk: TalkState
    let onPress: () -> Void
    let onRelease: (Duration) -> Void
    let onToggle: () -> Void

    @State private var pressedAt: ContinuousClock.Instant?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isActive: Bool { talk.activeSeat == seat }
    private var isBlocked: Bool { talk.activeSeat != nil && !isActive }
    private var prompts: SeatPrompts { language.info.prompts }

    var body: some View {
        Label(isActive ? prompts.listening : prompts.holdToTalk, systemImage: isActive ? "waveform" : "mic.fill")
            .font(.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.talkButtonHeight)
            .background(
                Theme.accent(seat).opacity(isBlocked ? Theme.Opacity.blockedControl : 1),
                in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            )
            .scaleEffect(isActive && !reduceMotion ? Theme.Motion.pulseScale : 1)
            .animation(isActive && !reduceMotion ? Theme.Motion.listeningPulse : .default, value: isActive)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard pressedAt == nil, !isBlocked else { return }
                        pressedAt = .now
                        onPress()
                    }
                    .onEnded { _ in
                        guard let start = pressedAt else { return }
                        pressedAt = nil
                        onRelease(.now - start)
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Talk in \(language.info.englishName)")
            .accessibilityValue(isActive ? "Listening" : "")
            .accessibilityHint(isActive ? "Activate to stop and translate" : "Activate to start listening")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onToggle() }
            .disabled(isBlocked)
    }
}
