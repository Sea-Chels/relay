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
                speechLocaleID: "en-US", translationCode: "en",
                prompts: SeatPrompts(
                    holdToTalk: "Hold to talk", listening: "Listening…", translating: "Translating…",
                    couldNotTranslate: "Couldn't translate", didNotCatch: "Didn't catch that. Try again."
                )
            )
        case .korean:
            LanguageInfo(
                nativeName: "한국어", englishName: "Korean",
                speechLocaleID: "ko-KR", translationCode: "ko",
                prompts: SeatPrompts(
                    holdToTalk: "누르고 말하세요", listening: "듣고 있어요…", translating: "번역 중…",
                    couldNotTranslate: "번역하지 못했어요", didNotCatch: "잘 못 들었어요. 다시 말해 주세요."
                )
            )
        case .spanish:
            LanguageInfo(
                nativeName: "Español", englishName: "Spanish",
                speechLocaleID: "es-MX", translationCode: "es",
                prompts: SeatPrompts(
                    holdToTalk: "Mantén pulsado para hablar", listening: "Escuchando…", translating: "Traduciendo…",
                    couldNotTranslate: "No se pudo traducir", didNotCatch: "No te entendí. Inténtalo de nuevo."
                )
            )
        case .mandarin:
            LanguageInfo(
                nativeName: "普通话", englishName: "Mandarin",
                speechLocaleID: "zh-CN", translationCode: "zh-Hans",
                prompts: SeatPrompts(
                    holdToTalk: "按住说话", listening: "正在聆听…", translating: "翻译中…",
                    couldNotTranslate: "无法翻译", didNotCatch: "没听清，请再说一遍。"
                )
            )
        case .cantonese:
            // Apple Translation has no spoken-Cantonese target; the Hong Kong transcriber writes
            // Traditional characters, so translation reads and writes Traditional Chinese.
            LanguageInfo(
                nativeName: "粵語", englishName: "Cantonese",
                speechLocaleID: "zh-HK", translationCode: "zh-Hant",
                prompts: SeatPrompts(
                    holdToTalk: "㩒住講嘢", listening: "聽緊…", translating: "翻譯緊…",
                    couldNotTranslate: "翻譯唔到", didNotCatch: "聽唔清楚，請再講多次。"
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
    public let prompts: SeatPrompts

    public var speechLocale: Locale { Locale(identifier: speechLocaleID) }
    public var translationLanguage: Locale.Language { Locale.Language(identifier: translationCode) }
}

/// Short UI strings shown to the person reading a seat, in that seat's language.
public struct SeatPrompts: Sendable, Equatable {
    public let holdToTalk: String
    public let listening: String
    public let translating: String
    public let couldNotTranslate: String
    public let didNotCatch: String
}
