import Foundation
import NaturalLanguage

/// One recognizer's reading of an utterance. In open-mic mode every seated language
/// transcribes the same audio, and the resolver decides which reading is real.
public struct Hypothesis: Sendable, Equatable {
    public let language: LanguageID
    public let text: String
    /// Mean per-word recognizer confidence, 0...1; nil when the recognizer didn't report one.
    public let confidence: Double?

    public init(language: LanguageID, text: String, confidence: Double?) {
        self.language = language
        self.text = text
        self.confidence = confidence
    }
}

public enum Script: Sendable {
    case latin, hangul, han

    func contains(_ scalar: Unicode.Scalar) -> Bool {
        switch self {
        case .latin:
            return ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
                || (0x00C0...0x024F).contains(scalar.value)
        case .hangul:
            return (0xAC00...0xD7AF).contains(scalar.value) || (0x1100...0x11FF).contains(scalar.value)
                || (0x3130...0x318F).contains(scalar.value)
        case .han:
            return (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
    }

    /// Share of the text's letters written in this script; 0 when the text has no letters.
    public func share(in text: String) -> Double {
        let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
        guard !letters.isEmpty else { return 0 }
        return Double(letters.filter(contains).count) / Double(letters.count)
    }
}

/// Decides which seated language an utterance was in.
///
/// Recognizer confidence carries the decision: on device, a recognizer hearing its own language
/// scored 0.77–0.88 while one hearing the other language dropped to 0.21–0.46. But a recognizer
/// hearing a foreign language sometimes returns a tiny fragment with high confidence (3 Hangul
/// syllables at 0.91 for a full English sentence), so coverage — how much of the speech the
/// transcript accounts for — weighs in too. Script is a small penalty for the wrong alphabet. Apple's text classifier is only a
/// tie-breaker between languages sharing a script (English vs Spanish): across scripts it is
/// useless, since any Hangul output reads as confidently "Korean", even a mangled English sentence.
///
/// When Whisper's language-ID step has heard the audio, its vote takes a share of each score: it judges
/// the sound itself, so it isn't fooled by a recognizer confidently writing a short word in the wrong language.
public enum LanguageResolver {
    public enum Decision: Sendable, Equatable {
        case heard(Hypothesis)
        /// The sound is clearly this language, but its recognizer wrote no words: usually a lone
        /// "oh" or "okay", which Apple's recognizers drop as disfluencies.
        case wordless(LanguageID)
        /// The sound is clearly this reading's language, but the recognizer caught only a fragment
        /// (on device: "you" for a whole question). Worth asking Whisper; keep this if it does no better.
        case weak(Hypothesis)
        case nothing
    }

    public struct Weights: Sendable {
        public var confidence = 0.6
        public var coverage = 0.25
        public var script = 0.15
        /// Added only when choosing among languages that share the leading reading's script.
        public var plausibility = 0.3
        /// Below this the "utterance" is most likely a cough, laugh or background noise.
        public var minimumScore = 0.3
        /// Share of the score taken by Whisper's audio vote, when there is one.
        public var spoken = 0.5
        /// An audio vote this sure, for a language whose recognizer wrote nothing, means a dropped filler word.
        public var wordlessSpoken = 0.8
        /// A reading below both of these, in the language the audio vote is sure of, is a fragment.
        public var weakCoverage = 0.5
        public var weakConfidence = 0.5

        public init() {}
    }

    /// Used when a recognizer reports no confidence: neutral, neither helps nor hurts.
    static let unknownConfidence = 0.5

    /// How strongly a text reads as `language` to Apple's on-device text classifier, 0...1.
    public static func plausibility(of text: String, as language: LanguageID) -> Double {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 10)
        return hypotheses[NLLanguage(rawValue: language.info.translationCode)] ?? 0
    }

    /// Share of `speechSeconds` the text accounts for at the language's typical speaking rate, 0...1.
    public static func coverage(of hypothesis: Hypothesis, speechSeconds: TimeInterval) -> Double {
        let expected = speechSeconds * hypothesis.language.info.lettersPerSecond
        guard expected > 0 else { return 0 }
        let letters = hypothesis.text.unicodeScalars.filter(\.properties.isAlphabetic).count
        return min(1, Double(letters) / expected)
    }

    /// Confidence, coverage and script fit, 0...1, blended with the audio vote when `spoken` has one.
    public static func score(
        _ hypothesis: Hypothesis, speechSeconds: TimeInterval,
        spoken: [LanguageID: Double]? = nil, weights: Weights = Weights()
    ) -> Double {
        let text = weights.confidence * (hypothesis.confidence ?? unknownConfidence)
            + weights.coverage * coverage(of: hypothesis, speechSeconds: speechSeconds)
            + weights.script * hypothesis.language.info.script.share(in: hypothesis.text)
        guard let vote = spoken?[hypothesis.language] else { return text }
        return (1 - weights.spoken) * text + weights.spoken * vote
    }

    /// What to do with an utterance: show a reading, recover a dropped word in a language, or ignore it.
    public static func decide(
        _ hypotheses: [Hypothesis],
        speechSeconds: TimeInterval,
        spoken: [LanguageID: Double]? = nil,
        plausibility: (String, LanguageID) -> Double = plausibility(of:as:),
        weights: Weights = Weights()
    ) -> Decision {
        if let spoken, let leader = SpokenLanguage.leader(of: spoken), leader.probability >= weights.wordlessSpoken {
            let reading = hypotheses.first { $0.language == leader.language && TranscriptText.hasWords($0.text) }
            guard let reading else { return .wordless(leader.language) }
            if coverage(of: reading, speechSeconds: speechSeconds) < weights.weakCoverage,
               (reading.confidence ?? unknownConfidence) < weights.weakConfidence {
                return .weak(reading)
            }
        }
        let heard = resolve(
            hypotheses, speechSeconds: speechSeconds, spoken: spoken, plausibility: plausibility, weights: weights
        )
        return heard.map(Decision.heard) ?? .nothing
    }

    /// The most believable reading that contains actual words of `speechSeconds` of speech, or nil when none clears the noise bar.
    public static func resolve(
        _ hypotheses: [Hypothesis],
        speechSeconds: TimeInterval,
        spoken: [LanguageID: Double]? = nil,
        plausibility: (String, LanguageID) -> Double = plausibility(of:as:),
        weights: Weights = Weights()
    ) -> Hypothesis? {
        let scored = hypotheses
            .filter { TranscriptText.hasWords($0.text) }
            .map { (hypothesis: $0, score: score($0, speechSeconds: speechSeconds, spoken: spoken, weights: weights)) }
        guard let leader = scored.max(by: { $0.score < $1.score }), leader.score >= weights.minimumScore else {
            return nil
        }
        let sameScript = scored.filter { $0.hypothesis.language.info.script == leader.hypothesis.language.info.script }
        guard sameScript.count > 1 else { return leader.hypothesis }
        return sameScript.max { lhs, rhs in
            lhs.score + weights.plausibility * plausibility(lhs.hypothesis.text, lhs.hypothesis.language)
                < rhs.score + weights.plausibility * plausibility(rhs.hypothesis.text, rhs.hypothesis.language)
        }?.hypothesis
    }
}
