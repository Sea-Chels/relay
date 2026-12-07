import Foundation

/// Decides where utterances start and end: the voice detector, unless the mic orb is held. While held,
/// everything is speech, pauses included, and letting go ends it.
public struct SpeechGate: Sendable {
    public private(set) var detector: VoiceActivityDetector
    public private(set) var isHeld = false
    /// A held utterance opens on the first audio after the press, so it never ends up with no audio
    /// (recognizers wait indefinitely to finalize audio they never got).
    private var heldIsOpen = false

    public var isSpeaking: Bool { (isHeld && heldIsOpen) || detector.isSpeaking }

    public init(detector: VoiceActivityDetector = VoiceActivityDetector()) {
        self.detector = detector
    }

    /// While held, the detector rests, so its noise floor doesn't learn the held speech as background.
    public mutating func process(level: Float, duration: TimeInterval) -> VoiceActivityDetector.Event? {
        guard isHeld else { return detector.process(level: level, duration: duration) }
        guard !heldIsOpen else { return nil }
        heldIsOpen = true
        return .started
    }

    /// An utterance the detector is hearing carries on as the held one.
    public mutating func hold() {
        guard !isHeld else { return }
        isHeld = true
        heldIsOpen = detector.cutOff()
    }

    /// `.ended` when letting go closes an utterance; nil when no audio came in while held.
    public mutating func release() -> VoiceActivityDetector.Event? {
        guard isHeld else { return nil }
        defer { (isHeld, heldIsOpen) = (false, false) }
        return heldIsOpen ? .ended : nil
    }

    /// Ends whatever is in progress, held or detected, for when the mic stops being listened to. True
    /// when an utterance was cut off.
    public mutating func cutOff() -> Bool {
        let wasSpeaking = isSpeaking
        (isHeld, heldIsOpen) = (false, false)
        _ = detector.cutOff()
        return wasSpeaking
    }
}
