import RelayCore
import SwiftUI

/// The mic. A tap toggles open mic, listening for every seated language at once; the caption says which.
/// Pressing and holding talks until letting go (see `MicPress`), a fallback for noisy places. With
/// headphones in, a sideways swipe, or the chip below, switches between the phone's mic and theirs.
/// Breathes while listening, pulses faster while someone is speaking.
struct MicOrb: View {
    let state: ListeningController.State
    let enabled: Bool
    let languages: [LanguageID]
    let toggle: () -> Void
    /// True when a hold starts, false when it's let go.
    let hold: (Bool) -> Void
    /// The mic listening now, and a way to switch it; nil switch when there's nothing to switch to.
    let micInUse: MicSetup.Port?
    let switchMic: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animating = false
    @GestureState private var touching = false
    @State private var press = MicPress()
    @State private var holding = false
    @State private var holdTimer: Task<Void, Never>?

    private var isOn: Bool { state != .off }
    private var isUsable: Bool { enabled || isOn }
    private var gradient: LinearGradient {
        LinearGradient(
            colors: [Theme.Palette.primary, Theme.Palette.partner], startPoint: .bottomLeading, endPoint: .topTrailing
        )
    }

    private var unique: [LanguageID] {
        languages.removingDuplicates()
    }

    private var canSwitchMic: Bool { isOn && switchMic != nil }

    var body: some View {
        VStack(spacing: 0) {
            orb
            Text(holding ? "Let go to finish" : unique.map(\.info.nativeName).joined(separator: " + "))
                .font(Theme.Typography.caption)
                .foregroundStyle(isOn ? Theme.Palette.ink : Theme.Palette.muted)
                .accessibilityHidden(true)
            if canSwitchMic, let switchMic {
                micChip(switchMic)
            }
        }
    }

    private func micChip(_ switchMic: @escaping () -> Void) -> some View {
        Button(action: switchMic) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: micInUse == .worn ? "headphones" : "iphone")
                    .foregroundStyle(Theme.Palette.primary)
                Text(micInUse.map(ListeningController.label) ?? "Mic")
                Image(systemName: "arrow.left.arrow.right")
                    .font(Theme.Icon.disclosure)
                    .foregroundStyle(Theme.Palette.muted)
            }
            .font(Theme.Typography.chip)
            .foregroundStyle(Theme.Palette.ink)
            .padding(.horizontal, Theme.Spacing.l)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .background(Theme.Palette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Palette.ink.opacity(Theme.Opacity.hairline)))
        }
        .buttonStyle(.plain)
        .padding(.top, Theme.Spacing.xs)
        .accessibilityLabel(micInUse.map(ListeningController.label) ?? "Mic")
        .accessibilityHint("Switches to the other mic")
    }

    private var orb: some View {
        ZStack {
            if isOn {
                Circle()
                    .fill(gradient)
                    .opacity(Theme.Opacity.glow)
                    .frame(width: Theme.Size.micGlow, height: Theme.Size.micGlow)
                    .scaleEffect(animating && !reduceMotion ? Theme.Motion.glowScale : 1)
                    .blur(radius: Theme.Spacing.m)
            }
            Circle()
                .fill(isOn ? AnyShapeStyle(gradient) : AnyShapeStyle(Theme.Palette.card))
                .frame(width: Theme.Size.micOrb, height: Theme.Size.micOrb)
                .shadow(color: Theme.Palette.ink.opacity(Theme.Opacity.hairline), radius: Theme.Spacing.s, y: 2)
            Image(systemName: icon)
                .font(Theme.Icon.control)
                .foregroundStyle(isOn ? Theme.Palette.onAccent : Theme.Palette.ink)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: Theme.Size.micGlow, height: Theme.Size.micGlow)
        .contentShape(Circle())
        .opacity(isUsable ? 1 : Theme.Opacity.disabled)
        // One gesture for both: a Button would also fire its tap when a hold is let go.
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touching) { _, touching, _ in touching = true }
                .onChanged { press.moved(dx: $0.translation.width, dy: $0.translation.height) }
        )
        .allowsHitTesting(isUsable)
        // `touching` also resets when the system cancels the touch, so a hold is never left running.
        .onChange(of: touching) { _, down in down ? pressed() : released() }
        .onChange(of: state, initial: true) { _, newState in
            animating = false
            guard newState != .off, !reduceMotion else { return }
            withAnimation(newState == .hearing ? Theme.Motion.speaking : Theme.Motion.breathe) {
                animating = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(isOn ? "Stop listening" : "Start listening")
        .accessibilityValue(
            "\(state == .hearing ? "Hearing speech" : isOn ? "Listening" : "Off"), "
                + "for \(unique.map(\.info.englishName).formatted(.list(type: .and)))"
        )
        .accessibilityHint(isUsable ? "Or touch and hold to talk, and let go to finish" : "Finish offline setup first")
        .accessibilityAction { if isUsable { toggle() } }
        .accessibilityActions {
            if canSwitchMic, let switchMic {
                Button("Switch mic", action: switchMic)
            }
        }
    }

    private func pressed() {
        guard press.pressed() else { return }
        holdTimer = Task {
            try? await Task.sleep(for: MicPress.holdDelay)
            guard !Task.isCancelled, press.heldLongEnough() == .startHold else { return }
            holding = true
            hold(true)
        }
    }

    private func released() {
        holdTimer?.cancel()
        holdTimer = nil
        switch press.released() {
        case .toggle: toggle()
        case .switchMic: if canSwitchMic { switchMic?() }
        case .endHold:
            holding = false
            hold(false)
        case .startHold, nil: break
        }
    }

    private var icon: String {
        switch state {
        case .off: "mic.fill"
        case .starting: "ellipsis"
        case .listening: "waveform"
        case .hearing: "waveform.badge.mic"
        }
    }
}
