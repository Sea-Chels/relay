import Foundation

/// A word as a recognizer heard it, with when it was said (seconds of audio).
public struct TimedWord: Sendable, Equatable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String
    public let confidence: Double?

    public init(start: TimeInterval, end: TimeInterval, text: String, confidence: Double?) {
        self.start = start
        self.end = end
        self.text = text
        self.confidence = confidence
    }

    var middle: TimeInterval { (start + end) / 2 }
}

/// Finds where one sentence is really two people in two languages, one straight after the other.
///
/// On device, the recognizer for the first speaker's language is sure of its words (0.85–1.0) until the
/// other person starts, then writes scraps it's unsure of (0.04–0.55) for the rest. The recognizer for the
/// second language mostly doesn't recover after hearing the first: it wrote nothing, or a word or two,
/// for whole Korean turns that followed English. So the change is found from the first recognizer
/// alone, and the words after it have to come from elsewhere (see `tail`): the app confirms the other
/// language by ear and asks Whisper for them.
public enum LanguageSwitch {
    public struct Change: Sendable, Equatable {
        /// Midway between the last sure word and the first unsure one.
        public let at: TimeInterval
        /// What was said before the change, in the language of the recognizer that lost track.
        public let before: Hypothesis
    }

    public struct Settings: Sendable {
        /// Each side must be at least this long, so a stumble or a mumbled last word isn't a turn.
        public var minimumSeconds: TimeInterval = 1
        /// Letter-weighted confidence the words before the change must reach...
        public var sure = 0.6
        /// ...and the words after it must stay below.
        public var unsure = 0.45
        /// The tail must hold at least this many letters of scraps; silence after a sentence is not a change.
        public var minimumTailLetters = 3
        /// How sure the language ID must be that the audio after the change is another language.
        public var confirmingVote = 0.8
        /// How far before the change a word of the second language may begin, since recognizers place
        /// word edges a little differently.
        public var overlap: TimeInterval = 0.25
        /// Where to look for the quiet moment between the two voices for Whisper's clip, around the change found
        /// from the words. Mostly after it: the first recognizer often turns unsure on its own last word, and
        /// Whisper given a scrap of the first language invents or loops, while one given a clip missing its
        /// first syllable reads the rest fine. Not much after it: a pause between the second person's words
        /// is quiet too.
        public var handoverBefore: TimeInterval = 0.2
        public var handoverAfter: TimeInterval = 0.5

        public init() {}
    }

    /// The likeliest point where one recognizer went from sure to unsure for the rest of the sentence: the
    /// cut that best separates sure letters before it from unsure ones after, among cuts that pass the settings.
    public static func find(
        _ readings: [LanguageID: [TimedWord]], settings: Settings = Settings()
    ) -> Change? {
        var best: (change: Change, fit: Double)?
        for (language, words) in readings {
            for cut in words.indices.dropLast() {
                let head = words[...cut], tail = words[(cut + 1)...]
                guard let first = head.first, let last = tail.last,
                      head[cut].end - first.start >= settings.minimumSeconds,
                      last.end - tail[cut + 1].start >= settings.minimumSeconds,
                      tail.reduce(0, { $0 + letters($1) }) >= settings.minimumTailLetters,
                      let sure = confidence(head), let unsure = confidence(tail),
                      sure >= settings.sure, unsure < settings.unsure,
                      surest(language, sure: sure, until: head[cut].end, in: readings)
                else { continue }
                let fit = sure * Double(head.reduce(0) { $0 + letters($1) }) + (1 - unsure) * Double(tail.reduce(0) { $0 + letters($1) })
                if fit > best?.fit ?? 0 {
                    let at = (head[cut].end + tail[cut + 1].start) / 2
                    best = (Change(at: at, before: hypothesis(language, Array(head))), fit)
                }
            }
        }
        return best?.change
    }

    /// Whether no other recognizer was as sure of the stretch before the change: one writing confident
    /// scraps of its language over clear speech in another isn't the first speaker.
    private static func surest(
        _ language: LanguageID, sure: Double, until end: TimeInterval, in readings: [LanguageID: [TimedWord]]
    ) -> Bool {
        readings.allSatisfy { other, words in
            other == language || (confidence(words.filter { $0.middle < end }[...]) ?? 0) < sure
        }
    }

    /// `language`'s own reading after the change, when its recognizer did catch the words; nil means ask Whisper.
    public static func tail(
        _ words: [TimedWord], after at: TimeInterval, language: LanguageID, settings: Settings = Settings()
    ) -> Hypothesis? {
        let after = words.filter { $0.start >= at - settings.overlap }
        guard let first = after.first, let last = after.last, last.end - first.start >= settings.minimumSeconds,
              let sure = confidence(after[...]), sure >= settings.sure
        else { return nil }
        return hypothesis(language, after)
    }

    /// The second language, when the language ID is sure the audio before the change is `before`'s language
    /// and the audio after it another. Both are needed: before a sentence cut mid-word, the right recognizer
    /// can miss the first second while another writes confident scraps there.
    public static func confirmed(
        before: [LanguageID: Double], after: [LanguageID: Double], change: Change, settings: Settings = Settings()
    ) -> LanguageID? {
        guard let first = SpokenLanguage.leader(of: before), first.language == change.before.language,
              first.probability >= settings.confirmingVote,
              let second = SpokenLanguage.leader(of: after), second.language != first.language,
              second.probability >= settings.confirmingVote
        else { return nil }
        return second.language
    }

    /// The words joined into one reading, with their letter-weighted confidence.
    static func hypothesis(_ language: LanguageID, _ words: [TimedWord]) -> Hypothesis {
        Hypothesis(language: language, text: TranscriptText.tidy(words.map(\.text).joined()), confidence: confidence(words[...]))
    }

    private static func letters(_ word: TimedWord) -> Int {
        word.text.unicodeScalars.filter(\.properties.isAlphabetic).count
    }

    private static func confidence(_ words: ArraySlice<TimedWord>) -> Double? {
        var weighted = 0.0, total = 0
        for word in words {
            guard let confidence = word.confidence else { continue }
            weighted += confidence * Double(letters(word))
            total += letters(word)
        }
        return total > 0 ? weighted / Double(total) : nil
    }
}
