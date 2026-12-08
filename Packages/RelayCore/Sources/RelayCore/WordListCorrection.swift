import Foundation

/// Words to listen for, for engines that can't take a list (Cohere): listed names put back where the
/// text has a capitalized word that sounds like one. Cohere capitalizes the names it hears even when it
/// misspells them ("Jun Ho", "Xiangzu Station"), and capitals keep ordinary words out of reach.
///
/// Tuned on Cohere's English output for the word-list and misheard benchmarks, clean and with noise: every
/// change it made there was right, and it changed none of about 500 everyday sentences
/// (docs/cohere-prototype.md). It misses names heard as very different sounds ("Zia Ian" for Seoyeon).
extension WordList {
    /// Spans this long at most are compared with listed entries.
    static let longestSpan = 3
    /// Matching sounds isn't enough: the spellings must also be this close (edit distance over length).
    static let farthestSpelling = 0.6

    /// Capitalized words that are usually just the start of a sentence, never part of a name.
    private static let commonWords: Set<String> = [
        "a", "an", "and", "are", "ask", "at", "but", "by", "can", "could", "did", "do", "does", "for", "from",
        "he", "i", "im", "in", "is", "it", "my", "of", "on", "or", "our", "please", "she", "should", "tell",
        "that", "the", "their", "these", "they", "this", "those", "to", "was", "we", "were", "will", "with",
        "would", "you", "your",
        "con", "de", "del", "el", "en", "es", "la", "las", "los", "para", "por", "que", "un", "una", "y",
    ]

    /// `text` with sound-alike capitalized spans replaced by listed entries, spelled as listed, and how
    /// many were replaced.
    public static func correct(_ text: String, words: [String]) -> (text: String, replaced: Int) {
        let listed = words.filter { !soundKey(of: $0).isEmpty }
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !listed.isEmpty, !tokens.isEmpty else { return (text, 0) }
        var output: [String] = []
        var replaced = 0
        var index = 0
        while index < tokens.count {
            let best = (1...longestSpan).compactMap { length -> (entry: String, length: Int, distance: Double)? in
                guard index + length <= tokens.count else { return nil }
                let span = tokens[index..<index + length]
                guard span.allSatisfy(isNameLike) else { return nil }
                return closest(to: span.joined(separator: " "), in: listed).map { ($0.entry, length, $0.distance) }
            }.min { $0.distance < $1.distance }
            if let best {
                output.append(best.entry + trailingPunctuation(of: tokens[index + best.length - 1]))
                index += best.length
                replaced += 1
            } else {
                output.append(tokens[index])
                index += 1
            }
        }
        return (replaced == 0 ? text : output.joined(separator: " "), replaced)
    }

    /// The listed entry that sounds like `span`, with how far apart their spellings are; nil when none
    /// does, or when `span` already is one.
    static func closest(to span: String, in listed: [String]) -> (entry: String, distance: Double)? {
        let spanKey = soundKey(of: span), spanLetters = letters(of: span)
        return listed.compactMap { entry -> (entry: String, distance: Double)? in
            let entryKey = soundKey(of: entry), entryLetters = letters(of: entry)
            guard spanLetters != entryLetters else { return nil }
            let soundDistance = editDistance(spanKey, entryKey)
            // A short key matches too many words to allow any difference.
            guard (soundDistance == 0 && entryKey.count >= 3) || (soundDistance <= 1 && entryKey.count >= 5) else {
                return nil
            }
            let spelling = Double(editDistance(spanLetters, entryLetters)) / Double(max(spanLetters.count, entryLetters.count))
            return spelling <= farthestSpelling ? (entry, spelling) : nil
        }.min { $0.distance < $1.distance }
    }

    /// Capitalized, not a common sentence-opening word, and no digits.
    private static func isNameLike(_ token: String) -> Bool {
        guard let first = token.first(where: \.isLetter), first.isUppercase else { return false }
        return !token.contains(where: \.isNumber) && !commonWords.contains(String(letters(of: token)))
    }

    /// Lowercased ASCII letters only, accents folded: "Joon-ho" → "joonho".
    static func letters(of text: String) -> [Character] {
        let folded: String = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return folded.filter { (letter: Character) in letter.isASCII && letter.isLetter }.map { $0 }
    }

    /// A rough sound of Latin-script text: consonants grouped by how alike they sound, any run of vowels
    /// (with h, w and y) as one "A", repeats collapsed. "Jun Ho" and "Joon-ho" are both SANA.
    static func soundKey(of text: String) -> [Character] {
        var spelled = String(letters(of: text))
        for (digraph, sound) in [("ph", "f"), ("th", "t"), ("sh", "s")] {
            spelled = spelled.replacingOccurrences(of: digraph, with: sound)
        }
        spelled = spelled.replacingOccurrences(of: "c(?=[eiy])", with: "s", options: .regularExpression)
        var key: [Character] = []
        for letter in spelled {
            guard let sound = soundGroup[letter], key.last != sound else { continue }
            key.append(sound)
        }
        return key
    }

    private static let soundGroup: [Character: Character] = {
        var groups: [Character: Character] = [:]
        for (letters, sound) in [("bpvf", "P"), ("dt", "T"), ("gkcq", "K"), ("szxj", "S"), ("lr", "R"), ("mn", "N"), ("aeiouyhw", "A")] {
            for letter in letters { groups[letter] = Character(sound) }
        }
        return groups
    }()

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var previous = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let next = min(row[j + 1] + 1, row[j] + 1, previous + (x == y ? 0 : 1))
                previous = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}
