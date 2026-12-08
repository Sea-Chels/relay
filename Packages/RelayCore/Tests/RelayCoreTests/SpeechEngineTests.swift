import Foundation
import Testing
@testable import RelayCore

struct SpeechEngineTests {
    @Test func higherAccuracyNeedsTheModelAndKnownLanguages() {
        #expect(SpeechEngine.higherAccuracy.effective(languages: [.english, .korean], modelAvailable: true) == .higherAccuracy)
        #expect(SpeechEngine.higherAccuracy.effective(languages: [.english, .korean], modelAvailable: false) == .standard)
        #expect(SpeechEngine.higherAccuracy.effective(languages: [.english, .cantonese], modelAvailable: true) == .standard)
        #expect(SpeechEngine.standard.effective(languages: [.english], modelAvailable: true) == .standard)
    }

    @Test func everyLanguageButCantoneseHasACohereToken() {
        #expect(LanguageID.allCases.filter { $0.cohereCode == nil } == [.cantonese])
    }

    @Test func settingsKeepTheEngine() throws {
        var settings = AppSettings()
        #expect(settings.speechEngine == .standard)
        settings.speechEngine = .higherAccuracy
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).speechEngine == .higherAccuracy)
    }
}

struct CohereReadingTests {
    @Test func promptsWithWhispersLeader() {
        #expect(CohereReading.prompt(vote: [.english: 0.3, .korean: 0.7], seated: [.english, .korean]) == .korean)
        #expect(CohereReading.prompt(vote: nil, seated: [.english, .korean]) == nil)
    }

    @Test func aLoneSeatedLanguageIsThePrompt() {
        #expect(CohereReading.prompt(vote: nil, seated: [.korean]) == .korean)
    }

    @Test func scriptDecidesTheLanguage() {
        let seated: [LanguageID] = [.english, .korean]
        #expect(CohereReading.language(of: "얼마예요?", prompted: .english, seated: seated) == .korean)
        #expect(CohereReading.language(of: "How much is it?", prompted: .korean, seated: seated) == .english)
    }

    @Test func sharedScriptFollowsThePrompt() {
        let seated: [LanguageID] = [.english, .spanish]
        #expect(CohereReading.language(of: "¿Cuánto cuesta?", prompted: .spanish, seated: seated) == .spanish)
        #expect(CohereReading.language(of: "How much?", prompted: nil, seated: seated) == .english)
    }

    @Test func noLettersKeepsThePrompt() {
        #expect(CohereReading.language(of: "7 15", prompted: .korean, seated: [.english, .korean]) == .korean)
    }
}
