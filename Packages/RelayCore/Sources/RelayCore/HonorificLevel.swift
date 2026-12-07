import Foundation

/// How Korean translations address the listener. Apple Translation mixes them freely, sometimes within one
/// sentence, so Relay rewrites its draft into the chosen one with Apple's on-device model and keeps the
/// rewrite only if `accepts` passes (see docs/benchmarks/korean-honorific-levels.md).
public enum HonorificLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    /// 합쇼체: -습니다/-ㅂ니다, as in 감사합니다.
    case formal
    /// 해요체: -요, as in 감사해요.
    case polite
    /// 반말: plain endings, as in 고마워.
    case casual

    public static let standard = HonorificLevel.polite

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .formal: "Formal"
        case .polite: "Polite"
        case .casual: "Casual"
        }
    }

    public var example: String {
        switch self {
        case .formal: "감사합니다"
        case .polite: "감사해요"
        case .casual: "고마워"
        }
    }

    /// Instructions for Apple's on-device model, which rewrites one draft per session.
    public var instructions: String {
        """
        You adjust Korean translations to one speech level for a live conversation. Keep the meaning, names \
        and numbers exactly as in the draft. Change only sentence endings and honorific forms the level needs, \
        plus anything that reads unnaturally at that level. Reply with the Korean sentence only. \
        Speech level: \(rule)
        """
    }

    public static func prompt(original: String, in language: LanguageID, draft: String) -> String {
        "\(language.info.englishName): \(original)\nKorean draft: \(draft)"
    }

    private var rule: String {
        switch self {
        case .formal: "합쇼체 (formal): end every sentence with -습니다/-ㅂ니다, questions with -습니까/-ㅂ니까, requests with -(으)십시오. Example: 감사합니다."
        case .polite: "해요체 (polite): end every sentence with -요 (-아요/-어요/-해요, -세요, -죠, -네요, 이에요/예요). Example: 감사해요."
        case .casual: "반말 (casual, between friends): plain endings with no -요 and no -니다 (-아/-어/-해, -야, -지, -자, -니?). Example: 고마워."
        }
    }

    /// The level a sentence ends in; nil for one with no Korean ending, or a lone word like 네 or 응,
    /// which every level uses.
    public static func of(sentence: String) -> HonorificLevel? {
        let words = sentence.split(whereSeparator: \.isWhitespace)
        guard let last = words.last.map(hangulCore), !last.isEmpty,
              words.count > 1 || last.count > 2
        else { return nil }
        if formalEndings.contains(where: last.hasSuffix) { return .formal }
        if last.hasSuffix("요") || last.hasSuffix("죠") { return .polite }
        return .casual
    }

    /// Whether `rewrite` can replace `draft` as a translation at this level: every sentence ends at the
    /// level, it asks as many questions, a suggestion ("let's") stays one, and its numbers and Latin-letter
    /// words (names, brands) are all still there. Anything else means the model changed more than the
    /// level, and the draft is kept.
    public func accepts(_ rewrite: String, draft: String) -> Bool {
        let sentences = Self.sentences(of: rewrite)
        guard !sentences.isEmpty,
              sentences.allSatisfy({ Self.of(sentence: $0).map { $0 == self } ?? true }),
              !sentences.contains(where: Self.isMalformed),
              rewrite.filter({ $0 == "?" }).count == draft.filter({ $0 == "?" }).count,
              Self.keptTokens(of: draft).isSubset(of: Self.keptTokens(of: rewrite))
        else { return false }
        let ratio = Double(rewrite.count) / Double(max(draft.count, 1))
        guard (0.5...2).contains(ratio) else { return false }
        let suggestions = Self.sentences(of: draft).filter(Self.isSuggestion).count
        return suggestions == 0 || sentences.filter { suggests($0) }.count >= suggestions
    }

    /// The model's reply as Relay would show it: without a "Korean:" label it sometimes adds, and with
    /// first-person words fixed for the level.
    public func cleaned(reply: String) -> String {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        for label in ["한국어:", "Korean:", "Korean draft:"] where text.hasPrefix(label) {
            text = text.dropFirst(label.count).trimmingCharacters(in: .whitespaces)
        }
        return fixingPronouns(in: text)
    }

    /// The first-person words for the level: 저/제 when formal or polite, 나/내 when casual. The on-device
    /// model often changes the endings but not these. Only whole words are swapped.
    public func fixingPronouns(in text: String) -> String {
        let humble = ["저는": "나는", "저도": "나도", "저를": "나를", "제가": "내가", "저한테": "나한테", "제": "내"]
        let pairs = self == .casual ? humble : Dictionary(uniqueKeysWithValues: humble.map { ($1, $0) })
        return text.split(separator: " ", omittingEmptySubsequences: false)
            .map { word in pairs[String(word)] ?? String(word) }
            .joined(separator: " ")
    }

    private static let formalEndings = ["니다", "니까", "십시오", "시오", "시다", "시지요"]
    private static let suggestionEndings = ["자", "시다", "시지요", "시죠"]

    /// Endings the model invents that aren't Korean, and sentences cut off after their object:
    /// - -자요 and -다요: a casual ending with -요 stuck on (가자요, 들었다요).
    /// - -습니다/-습니까 after a syllable with no final consonant (걸려습니까 for 걸립니까).
    /// - a last word ending in the object marker 을/를 (물 한 잔을), whose verb was dropped.
    private static func isMalformed(_ sentence: String) -> Bool {
        let core = hangulCore(of: sentence)
        if core.hasSuffix("자요") || core.hasSuffix("다요") || core.hasSuffix("을") || core.hasSuffix("를") { return true }
        guard core.hasSuffix("습니다") || core.hasSuffix("습니까"), core.count >= 4 else { return false }
        let before = core[core.index(core.endIndex, offsetBy: -4)]
        return !hasFinalConsonant(before)
    }

    /// Whether a Hangul syllable ends in a consonant (받침), as 먹 does and 가 doesn't.
    private static func hasFinalConsonant(_ syllable: Character) -> Bool {
        guard let value = syllable.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(value) else { return false }
        return (value - 0xAC00) % 28 != 0
    }

    /// A "let's" sentence: casual -자, or formal -ㅂ시다/-시지요.
    private static func isSuggestion(_ sentence: String) -> Bool {
        let core = hangulCore(of: sentence)
        return !sentence.contains("?") && suggestionEndings.contains(where: core.hasSuffix)
    }

    /// Whether a sentence at this level can be a suggestion. Polite -요 can't be told apart from a
    /// statement, so any -요 sentence counts.
    private func suggests(_ sentence: String) -> Bool {
        let core = Self.hangulCore(of: sentence)
        return switch self {
        case .formal: ["시다", "시지요", "시죠", "까요"].contains(where: core.hasSuffix)
        case .polite: core.hasSuffix("요") || core.hasSuffix("죠")
        case .casual: core.hasSuffix("자")
        }
    }

    public static func sentences(of text: String) -> [String] {
        text.split { ".?!…\n".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The last word's Hangul, without punctuation or trailing symbols.
    private static func hangulCore(of text: String) -> String {
        let last = text.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? text
        return String(last.reversed().drop { !isHangul($0) }.reversed().filter(isHangul))
    }

    private static func hangulCore(_ word: Substring) -> String {
        hangulCore(of: String(word))
    }

    private static func isHangul(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// Numbers and Latin-letter words: what a rewrite must never lose.
    private static func keptTokens(of text: String) -> Set<String> {
        var tokens: Set<String> = []
        var current = ""
        for character in text + " " {
            if character.isASCII, character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                tokens.insert(current.lowercased())
                current = ""
            }
        }
        return tokens
    }
}
