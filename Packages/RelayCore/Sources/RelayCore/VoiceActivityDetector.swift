import Foundation

/// Splits a continuous mic level stream into utterances. Energy-based with an adaptive noise floor:
/// speech is anything clearly louder than the recent background, so it works in quiet rooms and cafés alike.
public struct VoiceActivityDetector: Sendable {
    public struct Settings: Sendable {
        /// dB above the noise floor needed to start an utterance.
        public var onsetMargin: Float = 10
        /// dB above the noise floor needed to keep one going (hysteresis, so trailing syllables aren't cut).
        public var holdMargin: Float = 7
        /// dBFS; anything quieter is never speech, however silent the room.
        public var minimumLevel: Float = -52
        /// Seconds of loud audio before an utterance counts (filters clicks and taps).
        public var onset: TimeInterval = 0.12
        /// Seconds of quiet that end an utterance. Long enough to ride over a thinking pause mid-sentence.
        public var hangover: TimeInterval = 1.2
        /// Long monologues are cut here so translation keeps up.
        public var maxUtterance: TimeInterval = 15
        /// Seconds for the floor to rise toward louder background; it drops to quieter levels much faster.
        public var floorRiseTime: TimeInterval = 3
        /// Slower rise during an utterance so speech isn't absorbed, yet a sudden steady noise
        /// (walking into a café) still becomes background instead of an endless "utterance".
        public var floorRiseTimeWhileSpeaking: TimeInterval = 8
        public var floorFallTime: TimeInterval = 0.25
        public var initialFloor: Float = -60

        public init() {}
    }

    public enum Event: Equatable, Sendable {
        case started
        case ended
    }

    public let settings: Settings
    public private(set) var isSpeaking = false
    public private(set) var noiseFloor: Float
    private var loudFor: TimeInterval = 0
    private var quietFor: TimeInterval = 0
    private var speakingFor: TimeInterval = 0

    public init(settings: Settings = Settings()) {
        self.settings = settings
        self.noiseFloor = settings.initialFloor
    }

    /// Feed one buffer's level (dBFS) and length in seconds; returns an event when an utterance starts or ends.
    public mutating func process(level: Float, duration: TimeInterval) -> Event? {
        guard duration > 0, level.isFinite else { return nil }
        adaptFloor(to: level, over: duration)
        if isSpeaking {
            speakingFor += duration
            let threshold = max(noiseFloor + settings.holdMargin, settings.minimumLevel)
            quietFor = level < threshold ? quietFor + duration : 0
            guard quietFor >= settings.hangover || speakingFor >= settings.maxUtterance else { return nil }
            isSpeaking = false
            (loudFor, quietFor, speakingFor) = (0, 0, 0)
            return .ended
        }

        let threshold = max(noiseFloor + settings.onsetMargin, settings.minimumLevel)
        loudFor = level >= threshold ? loudFor + duration : 0
        guard loudFor >= settings.onset else { return nil }
        isSpeaking = true
        (speakingFor, quietFor, loudFor) = (loudFor, 0, 0)
        return .started
    }

    /// Ends an utterance in progress without waiting for quiet, for when the mic stops being listened
    /// to. The noise floor is kept, so detection picks up where it was when listening resumes. True when
    /// an utterance was cut off.
    public mutating func cutOff() -> Bool {
        let wasSpeaking = isSpeaking
        isSpeaking = false
        (loudFor, quietFor, speakingFor) = (0, 0, 0)
        return wasSpeaking
    }

    private mutating func adaptFloor(to level: Float, over duration: TimeInterval) {
        let timeConstant = if level < noiseFloor {
            settings.floorFallTime
        } else {
            isSpeaking ? settings.floorRiseTimeWhileSpeaking : settings.floorRiseTime
        }
        let blend = Float(min(1, duration / timeConstant))
        noiseFloor += (level - noiseFloor) * blend
    }
}
