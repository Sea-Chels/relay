import Foundation

/// Every language Relay knows about. Adding one means adding a case and its `info` entry — nothing else.
public enum LanguageID: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable, Identifiable {
    case english = "en"
    case korean = "ko"
    case spanish = "es"
    case mandarin = "zh-Hans"
    case cantonese = "yue"

    public var id: String { rawValue }

    public var info: LanguageInfo {
        switch self {
        case .english:
            LanguageInfo(
                nativeName: "English", englishName: "English",
                speechLocaleID: "en-US", translationCode: "en", script: .latin, lettersPerSecond: 11,
                whisperCode: "en", questionsByIntonation: false, wordListUsesDictation: true,
                prompts: SeatPrompts(
                    greeting: "Hi! Nice to meet you.", listening: "Listening…", translating: "Translating…", couldNotTranslate: "Couldn't translate",
                    mayBeMisheard: "May be misheard", fix: "Fix", needsDownload: "English needs a one-time download", download: "Download"
                )
            )
        case .korean:
            LanguageInfo(
                nativeName: "한국어", englishName: "Korean",
                speechLocaleID: "ko-KR", translationCode: "ko", script: .hangul, lettersPerSecond: 6,
                whisperCode: "ko", questionsByIntonation: true, wordListUsesDictation: false,
                prompts: SeatPrompts(
                    greeting: "안녕하세요! 만나서 반가워요.", listening: "듣고 있어요…", translating: "번역 중…", couldNotTranslate: "번역하지 못했어요",
                    mayBeMisheard: "잘못 들었을 수 있어요", fix: "고치기", needsDownload: "한국어는 한 번 다운로드해야 해요", download: "다운로드"
                )
            )
        case .spanish:
            LanguageInfo(
                nativeName: "Español", englishName: "Spanish",
                speechLocaleID: "es-MX", translationCode: "es", script: .latin, lettersPerSecond: 12,
                whisperCode: "es", questionsByIntonation: true, wordListUsesDictation: true,
                prompts: SeatPrompts(
                    greeting: "¡Hola! Mucho gusto.", listening: "Escuchando…", translating: "Traduciendo…", couldNotTranslate: "No se pudo traducir",
                    mayBeMisheard: "Puede que se haya oído mal", fix: "Corregir", needsDownload: "Español necesita una descarga única", download: "Descargar"
                )
            )
        case .mandarin:
            LanguageInfo(
                nativeName: "普通话", englishName: "Mandarin",
                speechLocaleID: "zh-CN", translationCode: "zh-Hans", script: .han, lettersPerSecond: 4.5,
                whisperCode: "zh", questionsByIntonation: false, wordListUsesDictation: false,
                prompts: SeatPrompts(
                    greeting: "你好！很高兴认识你。", listening: "正在聆听…", translating: "翻译中…", couldNotTranslate: "无法翻译",
                    mayBeMisheard: "可能听错了", fix: "修改", needsDownload: "普通话需要下载一次", download: "下载"
                )
            )
        case .cantonese:
            // Apple Translation has no spoken-Cantonese target; the Hong Kong transcriber writes
            // Traditional characters, so translation reads and writes Traditional Chinese.
            LanguageInfo(
                nativeName: "粵語", englishName: "Cantonese",
                speechLocaleID: "zh-HK", translationCode: "zh-Hant", script: .han, lettersPerSecond: 5,
                whisperCode: "yue", questionsByIntonation: false, wordListUsesDictation: false,
                prompts: SeatPrompts(
                    greeting: "你好！好高興識到你。", listening: "聽緊…", translating: "翻譯緊…", couldNotTranslate: "翻譯唔到",
                    mayBeMisheard: "可能聽錯咗", fix: "改", needsDownload: "粵語需要下載一次", download: "下載"
                )
            )
        }
    }
}

public struct LanguageInfo: Sendable, Equatable {
    public let nativeName: String
    public let englishName: String
    /// BCP-47 locale for the speech transcriber; the region selects the accent model.
    public let speechLocaleID: String
    /// BCP-47 language for the Translation framework.
    public let translationCode: String
    /// The writing system this language's transcripts use; a strong hint when resolving which language was spoken.
    public let script: Script
    /// Typical letters (Hangul/Han: syllables) per second of natural speech; tells a full
    /// transcript from a recognizer that only caught a fragment.
    public let lettersPerSecond: Double
    /// Whisper's language token, without the `<|…|>` wrapper. Smaller Whisper models have no `yue`
    /// token, so Cantonese gets no audio vote from them and falls back to the transcript resolver.
    public let whisperCode: String
    /// Whether a rising voice alone can turn a statement into a question ("밥 먹었어?"). English mostly
    /// marks questions with word order and Chinese with particles, so they don't rely on pitch.
    public let questionsByIntonation: Bool
    /// Whether "words to listen for" also runs Apple's dictation model, which takes a word list (the main
    /// recognizer ignores one), and takes listed words from it (see `WordList.merge`). On where it helped
    /// in testing: English and Spanish. Korean got no help and slower recognition, and Chinese has no
    /// spaces to line words up by. See docs/benchmarks/words-to-listen-for.md.
    public let wordListUsesDictation: Bool
    public let prompts: SeatPrompts

    public var speechLocale: Locale { Locale(identifier: speechLocaleID) }
    public var translationLanguage: Locale.Language { Locale.Language(identifier: translationCode) }
}

/// Short UI strings shown to the person reading a seat, in that seat's language.
public struct SeatPrompts: Sendable, Equatable {
    /// A first hello, for the welcome screen's preview of a conversation.
    public let greeting: String
    public let listening: String
    public let translating: String
    public let couldNotTranslate: String
    /// Marks a message the recognizer was unsure of (see `Misheard`).
    public let mayBeMisheard: String
    /// Opens a message for correcting.
    public let fix: String
    public let needsDownload: String
    public let download: String
}
