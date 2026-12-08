/// Turning Cohere's passes over one sentence into a reading in a seated language.
///
/// Cohere is told a language for each pass. Told the wrong one, it mostly still writes what was said, in
/// that language's own script ("yes." when told Korean), which gives the language away. But on a short
/// clip it can also force the sound into the told language ("네" came out as "Big." when told English).
/// So short or unclear sentences get one pass per seated language, and the reading written in the
/// language it was told, with the highest confidence, wins. On 20 one- and two-word clips in English and
/// Korean that picked the right language and text every time (docs/cohere-prototype.md).
public enum CohereReading {
    /// Below this, Cohere's own guidance is to tell it the language rather than let it guess.
    public static let shortSeconds = 4.0
    /// Whisper's vote at least this sure skips the extra passes on longer sentences.
    public static let sureVote = 0.8
    /// The mean token probability below which a Cohere reading is likely misheard, calibrated the same way
    /// as `Misheard.cutoff`: on the same 260 clips it flagged 58, 52 of them misheard (90%), 62% of all.
    public static let misheardBelow = 0.88

    public struct Pass: Sendable, Equatable {
        public let told: LanguageID
        public let text: String
        public let confidence: Double?

        public init(told: LanguageID, text: String, confidence: Double?) {
            self.told = told
            self.text = text
            self.confidence = confidence
        }
    }

    /// The languages to tell Cohere, one pass each: the only seated language; Whisper's leader for a
    /// longer sentence it's sure of; otherwise every seated language.
    public static func passes(vote: [LanguageID: Double]?, seated: [LanguageID], speechSeconds: Double) -> [LanguageID] {
        guard seated.count > 1 else { return seated }
        if speechSeconds >= shortSeconds, let leader = vote.flatMap(SpokenLanguage.leader(of:)),
           leader.probability >= sureVote, seated.contains(leader.language) {
            return [leader.language]
        }
        return seated
    }

    /// The best pass with words: one written in the language it was told, if any, by confidence.
    public static func pick(_ passes: [Pass], seated: [LanguageID]) -> Hypothesis? {
        let readings = passes.filter { TranscriptText.hasWords($0.text) }.compactMap { pass in
            language(of: pass.text, told: pass.told, seated: seated).map { (pass: pass, language: $0) }
        }
        let faithful = readings.filter { $0.language == $0.pass.told }
        let best = (faithful.isEmpty ? readings : faithful).max {
            ($0.pass.confidence ?? 0) < ($1.pass.confidence ?? 0)
        }
        return best.map {
            Hypothesis(language: $0.language, text: $0.pass.text, confidence: $0.pass.confidence.map(calibrated))
        }
    }

    /// Which seated language the text is in: the one whose script it's written in; between languages
    /// sharing a script, the one Cohere was told, else the first seated.
    public static func language(of text: String, told: LanguageID?, seated: [LanguageID]) -> LanguageID? {
        guard let best = seated.map({ $0.info.script.share(in: text) }).max(), best > 0 else { return told ?? seated.first }
        let matching = seated.filter { $0.info.script.share(in: text) == best }
        if let told, matching.contains(told) { return told }
        return matching.first
    }

    /// Cohere's mean token probability on Apple's confidence scale, so `Misheard.cutoff` means the same
    /// for both: `misheardBelow` lands on the cutoff, linearly on each side of it.
    public static func calibrated(_ confidence: Double) -> Double {
        let value = min(max(confidence, 0), 1)
        if value < misheardBelow {
            return value / misheardBelow * Misheard.cutoff
        }
        return Misheard.cutoff + (value - misheardBelow) / (1 - misheardBelow) * (1 - Misheard.cutoff)
    }
}
