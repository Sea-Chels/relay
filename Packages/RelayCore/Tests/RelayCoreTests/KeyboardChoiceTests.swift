import Testing
import RelayCore

@Suite struct KeyboardChoiceTests {
    private let installed = ["en-US", "emoji", "ko-KR", "zh-Hans", "es-ES", "zh-HK", "dictation"]

    @Test func picksEachLanguagesKeyboard() {
        #expect(KeyboardChoice.keyboard(for: .english, installed: installed) == "en-US")
        #expect(KeyboardChoice.keyboard(for: .korean, installed: installed) == "ko-KR")
        #expect(KeyboardChoice.keyboard(for: .mandarin, installed: installed) == "zh-Hans")
        #expect(KeyboardChoice.keyboard(for: .spanish, installed: installed) == "es-ES")
        #expect(KeyboardChoice.keyboard(for: .cantonese, installed: installed) == "zh-HK")
    }

    @Test func prefersTheClosestForm() {
        #expect(KeyboardChoice.keyboard(for: .english, installed: ["en-GB", "en-US"]) == "en-US")
        #expect(KeyboardChoice.keyboard(for: .spanish, installed: ["es-ES", "es-MX"]) == "es-MX")
        #expect(KeyboardChoice.keyboard(for: .cantonese, installed: ["zh-Hant", "yue-Hant"]) == "yue-Hant")
    }

    @Test func doesNotMistakeOneChineseForAnother() {
        #expect(KeyboardChoice.keyboard(for: .mandarin, installed: ["zh-Hant", "zh-HK"]) == nil)
        #expect(KeyboardChoice.keyboard(for: .cantonese, installed: ["zh-Hans"]) == nil)
    }

    @Test func nilWhenNotInstalled() {
        #expect(KeyboardChoice.keyboard(for: .korean, installed: ["en-US", "emoji"]) == nil)
        #expect(KeyboardChoice.keyboard(for: .english, installed: ["english-like", "enx"]) == nil)
    }
}
