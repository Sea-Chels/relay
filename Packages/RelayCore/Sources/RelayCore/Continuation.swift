import Foundation

/// A sentence cut while still being spoken (at a breath, or for running long; see
/// `VoiceActivityDetector.Cut`) carries on in the next one. Translating each half on its own reads
/// badly, worst into Korean, where the verb comes last, so the rest joins the same message and the
/// whole of it is translated again.
public enum Continuation {
    /// Past this, a monologue starts a new message anyway, so one bubble doesn't fill the screen.
    public static let maximumCharacters = 280
    /// The rest must start this soon after the first part was heard.
    public static let maximumGap: TimeInterval = 3

    /// Whether `rest` should join `previous`: the last message, heard by this phone just before, in the
    /// same language, recently, and not yet long.
    public static func joins(
        _ previous: Utterance?, rest: String, language: LanguageID, at start: Date
    ) -> Bool {
        guard let previous, previous.sourceLanguage == language,
              start.timeIntervalSince(previous.spokenAt) <= maximumGap,
              previous.sourceText.count + rest.count <= maximumCharacters
        else { return false }
        return true
    }

    /// The two parts as one sentence. The recognizer closes each part as a sentence, so a full stop before
    /// a lowercase continuation goes; anything else (a question mark, a capital, Korean) is kept.
    public static func join(_ first: String, _ rest: String, language: LanguageID) -> String {
        let first = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !first.isEmpty else { return rest }
        guard !rest.isEmpty else { return first }
        let separator = language.info.script == .han ? "" : " "
        var head = first
        if let next = rest.first, next.isLowercase, let last = head.last, last == "." || last == "。" {
            head.removeLast()
        }
        return head + separator + rest
    }

    /// Character-weighted, like a recognizer's own; whichever part has one when only one does.
    public static func confidence(_ first: Double?, _ firstLength: Int, _ rest: Double?, _ restLength: Int) -> Double? {
        switch (first, rest) {
        case let (first?, rest?):
            let total = firstLength + restLength
            return total > 0 ? (first * Double(firstLength) + rest * Double(restLength)) / Double(total) : first
        default:
            return first ?? rest
        }
    }
}
