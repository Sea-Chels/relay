import Foundation

/// Language evidence from the sound itself (Whisper's language-ID step), limited to the seated languages.
public enum SpokenLanguage {
    /// Softmax over the seated languages' raw Whisper scores, so the vote only weighs languages that
    /// could actually be speaking. Nil unless every seated language was scored and there is a choice
    /// to make: a vote that leaves one language out would unfairly favour the others.
    public static func probabilities(logits: [LanguageID: Float], among languages: [LanguageID]) -> [LanguageID: Double]? {
        let seated = Set(languages)
        guard seated.count > 1, seated.allSatisfy({ logits[$0]?.isFinite == true }) else { return nil }
        let peak = seated.map { Double(logits[$0] ?? 0) }.max() ?? 0
        let exponentials = Dictionary(uniqueKeysWithValues: seated.map { ($0, exp(Double(logits[$0] ?? 0) - peak)) })
        let total = exponentials.values.reduce(0, +)
        guard total > 0 else { return nil }
        return exponentials.mapValues { $0 / total }
    }

    /// The most likely language and its probability.
    public static func leader(of probabilities: [LanguageID: Double]) -> (language: LanguageID, probability: Double)? {
        probabilities.max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }
}

/// Whisper's own transcript of an utterance, used only when the sound is clearly one language but
/// Apple's recognizer for it wrote no words or clearly too few.
public struct WhisperReading: Sendable, Equatable {
    public let text: String
    /// Whisper's estimate that the clip holds no speech at all, 0...1.
    public let noSpeechProbability: Double
    /// Mean log-probability of the decoded tokens; very low means Whisper was guessing.
    public let averageLogProbability: Double

    public init(text: String, noSpeechProbability: Double, averageLogProbability: Double) {
        self.text = text
        self.noSpeechProbability = noSpeechProbability
        self.averageLogProbability = averageLogProbability
    }
}

/// Whisper's transcript as a stand-in when Apple's recognizer for the spoken language failed: dropped
/// fillers ("oh", "okay", "음") or a sentence it caught one word of.
public enum WhisperFallback {
    public struct Limits: Sendable {
        /// On longer clips Whisper's small model is more likely to invent text.
        public var maximumSpeechSeconds: TimeInterval = 6
        public var maximumNoSpeechProbability = 0.6
        public var minimumAverageLogProbability = -1.0

        public init() {}
    }

    /// The tidied text to show, or nil when the reading is more likely noise or invention than speech.
    public static func accept(_ reading: WhisperReading, speechSeconds: TimeInterval, limits: Limits = Limits()) -> String? {
        guard speechSeconds <= limits.maximumSpeechSeconds,
              reading.noSpeechProbability <= limits.maximumNoSpeechProbability,
              reading.averageLogProbability >= limits.minimumAverageLogProbability
        else { return nil }
        let text = TranscriptText.tidy(TranscriptText.withoutSoundTags(reading.text))
        return TranscriptText.hasWords(text) && !TranscriptText.loops(text) ? text : nil
    }

    /// The fuller of a weak recognizer reading and Whisper's accepted text. Never worse than the reading.
    public static func better(of weak: Hypothesis, and whisper: String?) -> Hypothesis {
        guard let whisper, letters(in: whisper) > letters(in: weak.text) else { return weak }
        return Hypothesis(language: weak.language, text: whisper, confidence: nil)
    }

    private static func letters(in text: String) -> Int {
        text.unicodeScalars.filter(\.properties.isAlphabetic).count
    }
}
