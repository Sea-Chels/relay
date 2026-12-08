import Foundation

/// Decides where utterances start and end: the voice detector, unless the mic orb is held. While held,
/// everything is speech, pauses included, and letting go ends it.
public struct SpeechGate: Sendable {
    public private(set) var detector: VoiceActivityDetector
    public private(set) var isHeld = false
    /// A held utterance opens on the first audio after the press, so it never ends up with no audio
    /// (recognizers wait indefinitely to finalize audio they never got).
    private var heldIsOpen = false
    /// The held utterance's talking time, quiet run and whether anything louder than the room came in:
    /// a long hold is split at a breath into sentence-sized messages, like open mic.
    private var heldFor: TimeInterval = 0
    private var heldQuietFor: TimeInterval = 0
    private var heldHeardSpeech = false

    public var isSpeaking: Bool { (isHeld && heldIsOpen) || detector.isSpeaking }
    /// How much quiet closed the last utterance, so it can be left out of its talking time.
    public private(set) var closingQuiet: TimeInterval = 0
    /// True when the last utterance was cut while the talking went on (see `Continuation`).
    public private(set) var endedMidTalk = false

    public init(detector: VoiceActivityDetector = VoiceActivityDetector()) {
        self.detector = detector
    }

    /// While held, the detector rests, so its noise floor doesn't learn the held speech as background.
    /// It still sets what counts as quiet, for splitting a long hold at a breath.
    public mutating func process(level: Float, duration: TimeInterval) -> VoiceActivityDetector.Event? {
        guard isHeld else {
            let event = detector.process(level: level, duration: duration)
            if event == .ended {
                closingQuiet = detector.closingQuiet
                endedMidTalk = detector.lastCut != .pause
            }
            return event
        }
        guard heldIsOpen else {
            heldIsOpen = true
            (heldFor, heldQuietFor, heldHeardSpeech) = (0, 0, false)
            return .started
        }
        let settings = detector.settings
        heldFor += duration
        let quiet = level < max(detector.noiseFloor + settings.holdMargin, settings.minimumLevel)
        heldQuietFor = quiet ? heldQuietFor + duration : 0
        heldHeardSpeech = heldHeardSpeech || !quiet
        switch settings.shouldEnd(speaking: heldFor, quiet: heldQuietFor) {
        case .tooLong?, .breath? where heldHeardSpeech:
            heldIsOpen = false
            closingQuiet = heldQuietFor
            endedMidTalk = true
            return .ended
        default:
            return nil
        }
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
        defer { (isHeld, heldIsOpen, closingQuiet, endedMidTalk) = (false, false, 0, false) }
        return heldIsOpen ? .ended : nil
    }

    /// Ends whatever is in progress, held or detected, for when the mic stops being listened to. True
    /// when an utterance was cut off.
    public mutating func cutOff() -> Bool {
        let wasSpeaking = isSpeaking
        (isHeld, heldIsOpen, endedMidTalk) = (false, false, false)
        _ = detector.cutOff()
        return wasSpeaking
    }
}
