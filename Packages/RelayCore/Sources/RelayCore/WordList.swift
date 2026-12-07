import Foundation

/// "Words to listen for": names, places and terms the speech recognizer would otherwise mishear. Apple's
/// main recognizer ignores word lists, so for some languages (see `LanguageInfo.wordListUsesDictation`)
/// Apple's dictation model hears the same audio with the list, and `merge` takes the listed words from it.
public enum WordList {
    public static let maximumCount = 100
    public static let maximumLength = 50

    /// Entries from text typed one per line or separated by commas: trimmed, without blanks or repeats
    /// (ignoring case), and capped.
    public static func clean(_ raw: String) -> [String] {
        var seen: Set<String> = []
        return raw.split { $0 == "\n" || $0 == "," }
            .map { String($0.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maximumLength)) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(maximumCount)
            .map { $0 }
    }

    /// The text as typed back into the editor.
    public static func text(of words: [String]) -> String {
        words.joined(separator: "\n")
    }

    /// `heard` (the main recognizer's text) with listed words taken from `dictated` (the dictation model's
    /// text, which knew the list). The two are lined up on the words they agree on; where they differ and
    /// everything dictation heard there is listed, its words replace the main recognizer's, spelled as
    /// listed. Anything else keeps the main recognizer's words, which are more accurate in general, and
    /// nothing is added where the main recognizer heard nothing. Returns the text and how many stretches
    /// were replaced.
    public static func merge(heard: String, dictated: String, words: [String]) -> (text: String, replaced: Int) {
        let listed = Dictionary(words.map { (key(of: $0), $0) }, uniquingKeysWith: { first, _ in first })
        let main = heard.split(whereSeparator: \.isWhitespace).map(String.init)
        let other = dictated.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !listed.isEmpty, !main.isEmpty, !other.isEmpty else { return (heard, 0) }

        var output: [String] = []
        var replaced = 0
        var (i, j) = (0, 0)
        for (anchorI, anchorJ) in anchors(main.map(key(of:)), other.map(key(of:))) + [(main.count, other.count)] {
            let mainSpan = main[i..<anchorI], otherSpan = other[j..<anchorJ]
            if let replacement = listedReplacement(for: otherSpan, in: listed), !mainSpan.isEmpty {
                output += replacement
                output[output.count - 1] += trailingPunctuation(of: mainSpan.last ?? "")
                replaced += 1
            } else {
                output += mainSpan
            }
            if anchorI < main.count { output.append(main[anchorI]) }
            (i, j) = (anchorI + 1, anchorJ + 1)
        }
        return (output.joined(separator: " "), replaced)
    }

    /// Letters and digits only, lowercased: "Joon-ho," and "joonho" are the same word.
    static func key(of text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// The span as listed entries, when it's exactly one entry or a run of single-word entries.
    private static func listedReplacement(for span: ArraySlice<String>, in listed: [String: String]) -> [String]? {
        guard !span.isEmpty else { return nil }
        if let whole = listed[span.map(key(of:)).joined()] { return [whole] }
        let each = span.map { listed[key(of: $0)] }
        return each.allSatisfy { $0 != nil } ? each.compactMap { $0 } : nil
    }

    private static func trailingPunctuation(of token: String) -> String {
        String(token.reversed().prefix { !$0.isLetter && !$0.isNumber }.reversed())
    }

    /// Index pairs of the longest run of words both texts share, in order (empty words never match).
    private static func anchors(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        var lengths = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lengths[i][j] = !a[i].isEmpty && a[i] == b[j]
                    ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var (i, j) = (0, 0)
        while i < a.count, j < b.count {
            if !a[i].isEmpty, a[i] == b[j] {
                pairs.append((i, j))
                (i, j) = (i + 1, j + 1)
            } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return pairs
    }
}
