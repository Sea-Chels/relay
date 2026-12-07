/// Which installed keyboard to type a language with, from the keyboards' language tags
/// (`UITextInputMode.primaryLanguage`: "en-US", "ko-KR", "zh-Hans", "emoji", …).
public enum KeyboardChoice {
    /// Tags to look for, best first. A tag also matches its regional forms: "ko" matches "ko-KR".
    static func preferredTags(for language: LanguageID) -> [String] {
        switch language {
        case .english: ["en-US", "en"]
        case .korean: ["ko"]
        case .spanish: ["es-MX", "es"]
        case .mandarin: ["zh-Hans"]
        case .cantonese: ["yue-Hant", "yue", "zh-HK", "zh-Hant"]
        }
    }

    /// The tag of the installed keyboard to use; nil when none suits the language.
    public static func keyboard(for language: LanguageID, installed: [String]) -> String? {
        for tag in preferredTags(for: language) {
            if let match = installed.first(where: { $0 == tag || $0.hasPrefix(tag + "-") }) { return match }
        }
        return nil
    }
}
