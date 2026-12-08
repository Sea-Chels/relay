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
        /// Past this many seconds of talking, a breath (`breath` of quiet) is enough to end the utterance,
        /// so someone who never pauses for `hangover` still gets translated sentence by sentence.
        public var sentence: TimeInterval = 5
        public var breath: TimeInterval = 0.3
        /// Talking without even a breath is cut here; the next utterance starts straight away.
        public var maxUtterance: TimeInterval = 10
        /// Seconds at the start spent learning the room's noise before anything counts as speech. The floor
        /// starts at `initialFloor`, so without this an ordinary room's hum opened an utterance at once and,
        /// with the floor rising slowly during speech, held it open for seconds.
        public var warmUp: TimeInterval = 0.5
        /// Seconds for the floor to rise toward louder background; it drops to quieter levels much faster.
        public var floorRiseTime: TimeInterval = 3
        /// Slower rise during an utterance so speech isn't absorbed, yet a sudden steady noise
        /// (walking into a café) still becomes background instead of an endless "utterance".
        public var floorRiseTimeWhileSpeaking: TimeInterval = 8
        public var floorFallTime: TimeInterval = 0.25
        /// The floor rises no higher than the quietest moment in this many seconds (see `QuietestRecent`).
        /// Rising toward the level itself let the voice become the floor in long nonstop talking, and five
        /// seconds of speech went unheard on an iPhone.
        public var floorWindow: TimeInterval = 4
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
    /// How much quiet closed the last utterance: none when it was cut for running long.
    public private(set) var closingQuiet: TimeInterval = 0
    /// Why the last utterance ended.
    public private(set) var lastCut: Cut?
    private var loudFor: TimeInterval = 0
    private var quietFor: TimeInterval = 0
    private var speakingFor: TimeInterval = 0
    private var heardFor: TimeInterval = 0
    private var quietest: QuietestRecent
    /// Seconds left in which a sentence cut mid-talk (at a breath, or for running long) is taken up again
    /// at the lower `holdMargin`, with the floor still rising slowly: the talking never stopped, and
    /// treating it as fresh let the floor climb toward the voice and lost seconds of it.
    private var carryOn: TimeInterval = 0

    public init(settings: Settings = Settings()) {
        self.settings = settings
        self.noiseFloor = settings.initialFloor
        self.quietest = QuietestRecent(window: settings.floorWindow)
    }

    /// Feed one buffer's level (dBFS) and length in seconds; returns an event when an utterance starts or ends.
    public mutating func process(level: Float, duration: TimeInterval) -> Event? {
        guard duration > 0, level.isFinite else { return nil }
        heardFor += duration
        quietest.add(level, duration: duration)
        guard heardFor > settings.warmUp else {
            learnRoom(level, over: duration)
            return nil
        }
        adaptFloor(to: level, over: duration)
        if isSpeaking {
            speakingFor += duration
            let threshold = max(noiseFloor + settings.holdMargin, settings.minimumLevel)
            quietFor = level < threshold ? quietFor + duration : 0
            let cut = settings.shouldEnd(speaking: speakingFor, quiet: quietFor)
            guard cut != nil else { return nil }
            isSpeaking = false
            closingQuiet = quietFor
            lastCut = cut
            carryOn = cut == .pause ? 0 : settings.hangover
            // Cut mid-sound: the talking goes on, so the next utterance needs no fresh onset.
            loudFor = cut == .tooLong && quietFor == 0 ? settings.onset : 0
            (quietFor, speakingFor) = (0, 0)
            return .ended
        }

        let margin = carryOn > 0 ? settings.holdMargin : settings.onsetMargin
        carryOn = max(0, carryOn - duration)
        let threshold = max(noiseFloor + margin, settings.minimumLevel)
        loudFor = level >= threshold ? loudFor + duration : 0
        guard loudFor >= settings.onset else { return nil }
        isSpeaking = true
        (speakingFor, quietFor, loudFor) = (loudFor, 0, 0)
        return .started
    }

    /// Why an utterance ends, given how long it has been talking and how long it has now been quiet.
    public enum Cut: Equatable, Sendable {
        case pause, breath, tooLong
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

    /// Follows the room quickly both ways, starting from the first level heard.
    private mutating func learnRoom(_ level: Float, over duration: TimeInterval) {
        let blend = heardFor == duration ? 1 : Float(min(1, duration / settings.floorFallTime))
        noiseFloor += (level - noiseFloor) * blend
    }

    private mutating func adaptFloor(to level: Float, over duration: TimeInterval) {
        if level < noiseFloor {
            noiseFloor += (level - noiseFloor) * Float(min(1, duration / settings.floorFallTime))
            return
        }
        let ceiling = min(level, quietest.level ?? level)
        guard ceiling > noiseFloor else { return }
        let riseTime = isSpeaking || carryOn > 0 ? settings.floorRiseTimeWhileSpeaking : settings.floorRiseTime
        noiseFloor += (ceiling - noiseFloor) * Float(min(1, duration / riseTime))
    }
}

extension VoiceActivityDetector.Settings {
    /// Nil while the utterance should carry on. Shared by open mic and the held orb (see `SpeechGate`).
    public func shouldEnd(speaking: TimeInterval, quiet: TimeInterval) -> VoiceActivityDetector.Cut? {
        if quiet >= hangover { return .pause }
        if speaking >= sentence, quiet >= breath { return .breath }
        if speaking >= maxUtterance { return .tooLong }
        return nil
    }
}
