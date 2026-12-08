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

    /// True when a phrase of up to `longest` words comes `times` times in a row, or one word `wordTimes`
    /// times: Whisper looping on audio it can't read ("이곳은 이곳은 이곳은 …"). People do repeat a word
    /// ("no no no no"), so a single word needs a longer run.
    public static func loops(_ text: String, times: Int = 4, wordTimes: Int = 6, longest: Int = 6) -> Bool {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        for length in 1...max(1, longest) {
            let times = length == 1 ? wordTimes : times
            guard words.count >= length * times else { continue }
            for start in 0...(words.count - length * times) {
                let phrase = words[start..<(start + length)]
                let repeated = (1..<times).allSatisfy { copy in
                    words[(start + copy * length)..<(start + (copy + 1) * length)].elementsEqual(phrase)
                }
                if repeated { return true }
            }
        }
        return false
    }

    /// True when the text has at least one letter: "…" or "," alone is a laugh or noise, not speech.
    public static func hasWords(_ text: String) -> Bool {
        text.unicodeScalars.contains(where: \.properties.isAlphabetic)
    }
}
