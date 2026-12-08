import Foundation

/// What a sentence still being spoken looks like so far, shown before it ends so nobody waits for a pause.
/// It is replaced by the finished message, which is read again from the whole sentence.
public struct LiveDraft: Equatable, Sendable {
    public var language: LanguageID
    public var text: String
    /// The draft in the other seated languages, as far as translation has caught up.
    public var translations: [LanguageID: String]

    public init(language: LanguageID, text: String, translations: [LanguageID: String] = [:]) {
        self.language = language
        self.text = text
        self.translations = translations
    }

    /// The draft as one seat reads it: the words themselves in their own language, otherwise the
    /// translation, or nil while there is none yet.
    public func text(in language: LanguageID) -> String? {
        language == self.language ? text : translations[language]
    }

    /// Takes new words. A translation of older words is kept until the new one arrives, so the other side
    /// never blanks; one in a language the draft is no longer in is dropped.
    public mutating func update(language: LanguageID, text: String) {
        if language != self.language { translations = [:] }
        self.language = language
        self.text = text
    }
}

/// Picks which recognizer's partial reading a draft shows. Every seated language hears every sentence,
/// and early on they all produce something, so the draft keeps its language until another reading is
/// clearly ahead: flipping between languages word by word would be hard to read.
public enum DraftPicker {
    /// How much better (in `LanguageResolver.score`) another language has to be to take over.
    public static let switchMargin = 0.15
    /// Fewer letters than this is too little to show or to judge a language by.
    public static let minimumLetters = 2

    public static func pick(
        _ readings: [Hypothesis], speechSeconds: TimeInterval, current: LanguageID?
    ) -> Hypothesis? {
        let scored = readings
            .filter { $0.text.filter(\.isLetter).count >= minimumLetters }
            .map { ($0, LanguageResolver.score($0, speechSeconds: speechSeconds)) }
        guard let best = scored.max(by: { $0.1 < $1.1 }) else { return nil }
        if let current, best.0.language != current,
           let kept = scored.first(where: { $0.0.language == current }), best.1 - kept.1 < switchMargin {
            return kept.0
        }
        return best.0
    }
}
