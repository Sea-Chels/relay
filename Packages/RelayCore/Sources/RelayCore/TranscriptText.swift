import Foundation

public enum TranscriptText {
    /// Apple's recognizers drop disfluencies ("oh", "um") and laughter but can leave "…" or a stray
    /// comma where they were. This removes those leftovers and the spacing they cause.
    public static func tidy(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "…", with: " ")
            .replacingOccurrences(of: #"\.{2,}"#, with: " ", options: .regularExpression)
        // Punctuation left with nothing between it, e.g. "well , , so" → "well, so".
        result = result.replacingOccurrences(of: #"([,،、，])(\s*[,،、，])+"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+([,.!?،、，。！？])"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        // A sentence can't open with the comma that stood in for a dropped "oh".
        while let first = result.unicodeScalars.first, CharacterSet.punctuationCharacters.contains(first) {
            result = String(result.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    /// Removes sound annotations such as "[LAUGHTER]", "(laughs)" or "*sigh*" that Whisper writes for non-speech.
    public static func withoutSoundTags(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*"#, with: " ", options: .regularExpression)
    }

    /// True when the text has at least one letter: "…" or "," alone is a laugh or noise, not speech.
    public static func hasWords(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: \.properties.isAlphabetic)
    }
}
