import RelayCore
import SwiftUI

/// The mic. A tap toggles open mic, listening for every seated language at once; the caption says which.
/// Pressing and holding talks until letting go (see `MicPress`), a fallback for noisy places. Breathes
/// while listening, pulses faster while someone is speaking.
struct MicOrb: View {
    let state: ListeningController.State
    let enabled: Bool
    let languages: [LanguageID]
    let toggle: () -> Void
    /// True when a hold starts, false when it's let go.
    let hold: (Bool) -> Void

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
            colors: [Theme.Palette.indigo, Theme.Palette.coral], startPoint: .bottomLeading, endPoint: .topTrailing
        )
    }

    private var unique: [LanguageID] {
        languages.removingDuplicates()
    }

    var body: some View {
        VStack(spacing: 0) {
            orb
            Text(holding ? "Let go to finish" : unique.map(\.info.nativeName).joined(separator: " + "))
                .font(Theme.Typography.caption)
                .foregroundStyle(isOn ? Theme.Palette.ink : Theme.Palette.muted)
                .accessibilityHidden(true)
        }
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
                .foregroundStyle(isOn ? .white : Theme.Palette.ink)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: Theme.Size.micGlow, height: Theme.Size.micGlow)
        .contentShape(Circle())
        .opacity(isUsable ? 1 : Theme.Opacity.disabled)
        // One gesture for both: a Button would also fire its tap when a hold is let go.
        .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, touching, _ in touching = true })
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
