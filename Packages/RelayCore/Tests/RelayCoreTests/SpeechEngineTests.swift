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
    private let seated: [LanguageID] = [.english, .korean]

    @Test func aLoneSeatedLanguageGetsOnePass() {
        #expect(CohereReading.passes(vote: nil, seated: [.korean], speechSeconds: 1) == [.korean])
    }

    @Test func aLongSentenceWithASureVoteGetsOnePass() {
        #expect(CohereReading.passes(vote: [.english: 0.1, .korean: 0.9], seated: seated, speechSeconds: 6) == [.korean])
    }

    @Test func shortOrUnsureSentencesGetEverySeatedLanguage() {
        #expect(CohereReading.passes(vote: [.english: 0.1, .korean: 0.9], seated: seated, speechSeconds: 1.2) == seated)
        #expect(CohereReading.passes(vote: [.english: 0.4, .korean: 0.6], seated: seated, speechSeconds: 6) == seated)
        #expect(CohereReading.passes(vote: nil, seated: seated, speechSeconds: 6) == seated)
    }

    /// Both passes over each of the 20 short clips measured on the Mac (docs/cohere-prototype.md):
    /// the clip's language, then what Cohere wrote told English and told Korean, with mean confidences.
    private static let shortClips: [(said: LanguageID, english: (String, Double), korean: (String, Double))] = [
        (.english, ("Yes.", 1.00), ("yes.", 0.68)),
        (.english, ("No.", 0.83), ("no.", 0.88)),
        (.english, ("Okay.", 1.00), ("오케이.", 0.82)),
        (.english, ("Thanks.", 1.00), ("thanks.", 0.84)),
        (.english, ("Sure.", 0.96), ("sure.", 0.86)),
        (.english, ("Hello.", 0.75), ("hello.", 0.86)),
        (.english, ("Really?", 1.00), ("really?", 0.63)),
        (.english, ("Wait.", 0.79), ("wait.", 0.78)),
        (.english, ("Sorry?", 0.77), ("sorry.", 0.81)),
        (.english, ("Great, thanks.", 0.98), ("great, thanks.", 0.92)),
        (.korean, ("Big.", 0.61), ("네.", 0.94)),
        (.korean, ("아니요.", 0.78), ("아니요.", 0.96)),
        (.korean, ("감사합니다.", 1.00), ("감사합니다.", 1.00)),
        (.korean, ("to L.", 0.40), ("좋아요.", 0.79)),
        (.korean, ("맞아요.", 0.96), ("맞아요.", 1.00)),
        (.korean, ("잠깐만요.", 0.97), ("잠깐만요.", 1.00)),
        (.korean, ("진짜?", 0.63), ("진짜?", 0.74)),
        (.korean, ("괜찮아요.", 1.00), ("괜찮아요.", 1.00)),
        (.korean, ("What about?", 0.40), ("뭐라고요?", 1.00)),
        (.korean, ("Then", 0.25), ("응.", 0.67)),
    ]

    @Test(arguments: shortClips.indices)
    func shortClipsGetTheirLanguage(index: Int) throws {
        let clip = Self.shortClips[index]
        let picked = try #require(CohereReading.pick([
            .init(told: .english, text: clip.english.0, confidence: clip.english.1),
            .init(told: .korean, text: clip.korean.0, confidence: clip.korean.1),
        ], seated: seated))
        #expect(picked.language == clip.said)
        let expected = clip.said == .english ? clip.english.0 : clip.korean.0
        #expect(picked.text == expected)
    }

    @Test func aReadingWithoutWordsIsNothing() {
        #expect(CohereReading.pick([.init(told: .english, text: "…", confidence: 0.9)], seated: seated) == nil)
    }

    @Test func scriptDecidesTheLanguage() {
        #expect(CohereReading.language(of: "얼마예요?", told: .english, seated: seated) == .korean)
        #expect(CohereReading.language(of: "How much is it?", told: .korean, seated: seated) == .english)
    }

    @Test func sharedScriptFollowsWhatItWasTold() {
        let seated: [LanguageID] = [.english, .spanish]
        #expect(CohereReading.language(of: "¿Cuánto cuesta?", told: .spanish, seated: seated) == .spanish)
        #expect(CohereReading.language(of: "How much?", told: nil, seated: seated) == .english)
    }

    @Test func calibrationPutsCoheresCutoffOnApples() {
        #expect(abs(CohereReading.calibrated(CohereReading.misheardBelow) - Misheard.cutoff) < 1e-9)
        #expect(CohereReading.calibrated(1) == 1)
        #expect(CohereReading.calibrated(0) == 0)
        #expect(Misheard.isLikely(confidence: CohereReading.calibrated(0.87)))
        #expect(!Misheard.isLikely(confidence: CohereReading.calibrated(0.89)))
        let values = stride(from: 0.0, through: 1.0, by: 0.05).map(CohereReading.calibrated)
        #expect(zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
    }
}
