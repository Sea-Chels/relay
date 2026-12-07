import Foundation

/// Pitch of voiced speech, by normalized autocorrelation. Small and dependency-free: good enough to
/// see whether a voice rises at the end of a sentence, not for music.
public enum PitchTracker {
    /// High enough for a high voice's question rise; a lower ceiling reads such a rise at half its pitch.
    public static let range: ClosedRange<Double> = 70...700
    /// Below this normalized correlation a frame is noise or a consonant, not a voiced vowel. Real voices
    /// with a moving pitch rarely reach the 0.9+ of a steady tone.
    static let voicing = 0.55

    /// The fundamental frequency of one frame in Hz, or nil when it isn't clearly voiced.
    public static func frequency(of frame: ArraySlice<Float>, sampleRate: Double) -> Double? {
        let samples = Array(frame)
        let shortest = Int(sampleRate / range.upperBound)
        let longest = min(Int(sampleRate / range.lowerBound), samples.count / 2)
        guard shortest > 0, longest > shortest else { return nil }
        var correlations: [(lag: Int, value: Double)] = []
        for lag in shortest...longest {
            var cross = 0.0, head = 0.0, tail = 0.0
            for index in 0..<(samples.count - lag) {
                let a = Double(samples[index]), b = Double(samples[index + lag])
                cross += a * b
                head += a * a
                tail += b * b
            }
            guard head > 0, tail > 0 else { continue }
            correlations.append((lag, cross / (head * tail).squareRoot()))
        }
        guard let peak = correlations.map(\.value).max(), peak >= voicing else { return nil }
        // The first peak close to the best one is the true period; later ones are its multiples.
        guard var index = correlations.firstIndex(where: { $0.value >= peak * 0.9 }) else { return nil }
        while index + 1 < correlations.count, correlations[index + 1].value > correlations[index].value {
            index += 1
        }
        // Fit a parabola through the peak and its neighbours for a period between whole samples.
        var lag = Double(correlations[index].lag)
        if index > 0, index + 1 < correlations.count {
            let (left, middle, right) = (correlations[index - 1].value, correlations[index].value, correlations[index + 1].value)
            let curvature = left - 2 * middle + right
            if curvature < 0 { lag += 0.5 * (left - right) / curvature }
        }
        return sampleRate / lag
    }
}

/// How a sentence's pitch moves at its end.
public enum Intonation {
    public struct Settings: Sendable {
        /// Short frames: a question's rise can change pitch quickly, and a long frame smears it into noise.
        public var frameSeconds = 0.03
        public var hopSeconds = 0.02
        /// Only the end of the recording matters; earlier speech is skipped to keep the work small.
        public var analysisSeconds = 3.0
        /// The sentence's ending: its last voiced stretch of this length, about one syllable…
        public var endingSeconds = 0.25
        /// …compared with the voiced speech just before it.
        public var bodySeconds = 0.8
        /// Frames quieter than this, relative to the loudest, are background and ignored. Generous,
        /// because the final syllable is often softer than the rest of the sentence.
        public var quietDecibels: Float = -35
        public var minimumFrames = 4

        public init() {}
    }

    /// One analysis frame: when it starts (seconds into the analysed stretch), how loud, and its pitch if voiced.
    public struct Frame: Sendable, Equatable {
        public let time: Double
        public let decibels: Float
        public let hz: Double?
    }

    public struct Measurement: Sendable, Equatable {
        /// Typical pitch of the speech before the ending, Hz.
        public let bodyHz: Double
        /// Near the top of the ending's pitch, Hz: a question's rise peaks at the very end, so a median would hide it.
        public let endingHz: Double
        /// Positive when the voice rises at the end.
        public var semitones: Double { 12 * log2(endingHz / bodyHz) }
    }

    /// Semitones the voice rises (positive) or falls over the sentence's ending, or nil when there
    /// isn't enough voiced speech to tell.
    public static func finalRise(of input: [Float], sampleRate inputRate: Double, settings: Settings = Settings()) -> Double? {
        measure(input, sampleRate: inputRate, settings: settings)?.semitones
    }

    public static func measure(_ input: [Float], sampleRate inputRate: Double, settings: Settings = Settings()) -> Measurement? {
        measure(contour(input, sampleRate: inputRate, settings: settings), settings: settings)
    }

    public static func measure(_ frames: [Frame], settings: Settings = Settings()) -> Measurement? {
        guard let loudest = frames.map(\.decibels).max() else { return nil }
        let needed = Int((settings.endingSeconds + settings.bodySeconds) / settings.hopSeconds)
        let voiced = frames.filter { $0.decibels >= loudest + settings.quietDecibels }.compactMap(\.hz).suffix(needed)
        let pitches = smoothed(foldingOctaveErrors(Array(voiced)))
        let endingCount = Int(settings.endingSeconds / settings.hopSeconds)
        guard pitches.count >= endingCount + settings.minimumFrames else { return nil }
        let ending = percentile(0.8, of: pitches.suffix(endingCount))
        let body = percentile(0.5, of: pitches.dropLast(endingCount))
        guard ending > 0, body > 0 else { return nil }
        return Measurement(bodyHz: body, endingHz: ending)
    }

    /// Level and pitch of every frame in the last `analysisSeconds` of the recording.
    public static func contour(_ input: [Float], sampleRate inputRate: Double, settings: Settings = Settings()) -> [Frame] {
        let tail = Array(input.suffix(Int(settings.analysisSeconds * inputRate)))
        // Speech pitch sits far below 4 kHz, so half of 16 kHz loses nothing and quarters the work.
        let (samples, sampleRate) = inputRate >= 16_000 ? (halved(tail), inputRate / 2) : (tail, inputRate)
        let frame = Int(settings.frameSeconds * sampleRate), hop = Int(settings.hopSeconds * sampleRate)
        guard frame > 0, hop > 0, samples.count >= frame else { return [] }
        return stride(from: 0, through: samples.count - frame, by: hop).map { start in
            let window = samples[start..<(start + frame)]
            return Frame(
                time: Double(start) / sampleRate,
                decibels: AudioMath.rmsDecibels(of: window),
                hz: PitchTracker.frequency(of: window, sampleRate: sampleRate)
            )
        }
    }

    /// Pitch trackers often lock onto half or double the true pitch on breathy or creaky frames. A real
    /// voice never jumps an octave between syllables, so anything that far from the speaker's typical
    /// pitch is folded back by octaves.
    static func foldingOctaveErrors(_ pitches: [Double]) -> [Double] {
        let typical = percentile(0.5, of: pitches)
        guard typical > 0 else { return pitches }
        return pitches.map { pitch in
            var folded = pitch
            while folded > typical * octaveFoldRatio { folded /= 2 }
            while folded < typical / octaveFoldRatio { folded *= 2 }
            return folded
        }
    }

    /// Beyond this ratio from the typical pitch (about 10 semitones) a reading is an octave error, not intonation.
    static let octaveFoldRatio = 1.8

    /// Running median over 5 frames: removes single-frame spikes but keeps a rise that lasts a syllable.
    static func smoothed(_ pitches: [Double]) -> [Double] {
        pitches.indices.map { index in
            percentile(0.5, of: pitches[max(0, index - 2)...min(pitches.count - 1, index + 2)])
        }
    }

    private static func halved(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count - 1, by: 2).map { (samples[$0] + samples[$0 + 1]) / 2 }
    }

    private static func percentile<C: Collection>(_ fraction: Double, of values: C) -> Double where C.Element == Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * fraction))]
    }
}

/// Puts back the question mark a recognizer leaves off when only the voice or the ending says "question".
public enum QuestionMark {
    /// A rise this large at the end reads as a question. A falling or flat statement is near 0 or below.
    public static let risingSemitones = 4.0

    public static func punctuate(_ text: String, language: LanguageID, finalRise: Double?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasSuffix("?"), !trimmed.hasSuffix("？") else { return text }
        let rising = language.info.questionsByIntonation && (finalRise ?? 0) >= risingSemitones
        guard rising || KoreanEndings.isQuestion(trimmed, language: language) else { return text }
        var body = trimmed
        while let last = body.last, ".。!！".contains(last) {
            body.removeLast()
        }
        return language == .spanish && !body.hasPrefix("¿") ? "¿\(body)?" : "\(body)?"
    }
}

/// Korean sentence endings that only ever ask. Each rule is checked in order; the tests cover
/// look-alikes that must not match (니까 "because", 아니 "no").
public enum KoreanEndings {
    private static let hangulBase: UInt32 = 0xAC00
    private static let finalRieul: UInt32 = 8
    private static let finalBieup: UInt32 = 17

    public static func isQuestion(_ text: String, language: LanguageID) -> Bool {
        guard language == .korean else { return false }
        let syllables = text.unicodeScalars.filter { (0xAC00...0xD7A3).contains($0.value) }.map(\.value)
        guard let last = syllables.last else { return false }
        let tail = String(String.UnicodeScalarView(syllables.suffix(3).compactMap(Unicode.Scalar.init)))
        let before = { (offset: Int) -> UInt32? in
            syllables.count > offset ? syllables[syllables.count - 1 - offset] : nil
        }
        // -ㅂ니까 (갑니까, 습니까); not 가니까 "because".
        if tail.hasSuffix("니까"), let stem = before(2), finalConsonant(of: stem) == finalBieup { return true }
        // -ㄹ까 / -ㄹ까요 (할까요, 갈까); not 바쁘니까요.
        if last == scalar("까"), let stem = before(1), finalConsonant(of: stem) == finalRieul { return true }
        if tail.hasSuffix("까요"), let stem = before(2), finalConsonant(of: stem) == finalRieul { return true }
        if tail.hasSuffix("나요") || tail.hasSuffix("냐") { return true }
        return false
    }

    private static func finalConsonant(of syllable: UInt32) -> UInt32 {
        (syllable - hangulBase) % 28
    }

    private static func scalar(_ character: String) -> UInt32 {
        character.unicodeScalars.first?.value ?? 0
    }
}
