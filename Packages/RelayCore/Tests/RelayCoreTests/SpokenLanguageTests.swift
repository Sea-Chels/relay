import Foundation
import Testing
@testable import RelayCore

@Suite struct SpokenLanguageTests {
    @Test func softmaxOverSeatedLanguagesOnly() throws {
        let probabilities = try #require(SpokenLanguage.probabilities(
            logits: [.english: 2, .korean: 0, .spanish: 9], among: [.english, .korean]
        ))
        #expect(probabilities.keys.sorted { $0.rawValue < $1.rawValue } == [.english, .korean])
        #expect(abs(probabilities[.english, default: 0] - 1 / (1 + exp(-2))) < 1e-9)
        #expect(abs(probabilities.values.reduce(0, +) - 1) < 1e-9)
    }

    @Test func largeLogitsDoNotOverflow() throws {
        let probabilities = try #require(SpokenLanguage.probabilities(
            logits: [.english: 900, .korean: 890], among: [.english, .korean]
        ))
        #expect(probabilities[.english, default: 0] > 0.99)
    }

    @Test func noVoteWithoutAChoiceOrWithAMissingLanguage() {
        #expect(SpokenLanguage.probabilities(logits: [.english: 1], among: [.english, .english]) == nil)
        // Tiny Whisper has no Cantonese token.
        #expect(SpokenLanguage.probabilities(logits: [.mandarin: 1], among: [.mandarin, .cantonese]) == nil)
        #expect(SpokenLanguage.probabilities(logits: [.english: 1, .korean: -.infinity], among: [.english, .korean]) == nil)
    }

    @Test func everyLanguageHasAWhisperCode() {
        for language in LanguageID.allCases {
            #expect(!language.info.whisperCode.isEmpty)
        }
    }
}

@Suite struct AudioVoteResolverTests {
    /// From the device: "okay" in English, where the Korean recognizer wrote 오케이 with full confidence.
    @Test func audioVoteOverridesAConfidentWrongLanguageWord() {
        let korean = Hypothesis(language: .korean, text: "오케이", confidence: 1.0)
        let english = Hypothesis(language: .english, text: "Okay", confidence: 0.66)
        let withoutAudio = LanguageResolver.decide([korean, english], speechSeconds: 0.3, plausibility: { _, _ in 0 })
        #expect(withoutAudio == .heard(korean))
        let withAudio = LanguageResolver.decide(
            [korean, english], speechSeconds: 0.3, spoken: [.english: 0.9, .korean: 0.1], plausibility: { _, _ in 0 }
        )
        #expect(withAudio == .heard(english))
    }

    @Test func unsureAudioVoteLeavesClearTranscriptsInCharge() {
        let english = Hypothesis(language: .english, text: "Where is the train station", confidence: 0.9)
        let korean = Hypothesis(language: .korean, text: "웨어", confidence: 0.3)
        let decision = LanguageResolver.decide(
            [english, korean], speechSeconds: 2, spoken: [.english: 0.45, .korean: 0.55], plausibility: { _, _ in 0 }
        )
        #expect(decision == .heard(english))
    }

    @Test func confidentAudioWithNoWordsMeansADroppedFiller() {
        let english = Hypothesis(language: .english, text: "…", confidence: 0.95)
        let korean = Hypothesis(language: .korean, text: "오", confidence: 0.9)
        let decision = LanguageResolver.decide(
            [english, korean], speechSeconds: 0.4, spoken: [.english: 0.92, .korean: 0.08], plausibility: { _, _ in 0 }
        )
        #expect(decision == .wordless(.english))
    }

    @Test func laughterWithNoClearLanguageIsIgnored() {
        let korean = Hypothesis(language: .korean, text: "…", confidence: 0.88)
        let english = Hypothesis(language: .english, text: "", confidence: nil)
        let decision = LanguageResolver.decide(
            [korean, english], speechSeconds: 2.7, spoken: [.english: 0.6, .korean: 0.4], plausibility: { _, _ in 0 }
        )
        #expect(decision == .nothing)
    }
}

@Suite struct FillerRecoveryTests {
    private func reading(_ text: String, noSpeech: Double = 0.1, logProbability: Double = -0.3) -> WhisperReading {
        WhisperReading(text: text, noSpeechProbability: noSpeech, averageLogProbability: logProbability)
    }

    @Test func acceptsAShortClearFiller() {
        #expect(FillerRecovery.accept(reading(" Oh."), speechSeconds: 0.4) == "Oh.")
        #expect(FillerRecovery.accept(reading("Okay, okay."), speechSeconds: 0.9) == "Okay, okay.")
    }

    @Test func rejectsNoiseGuessesAndLongClips() {
        #expect(FillerRecovery.accept(reading("Oh.", noSpeech: 0.8), speechSeconds: 0.4) == nil)
        #expect(FillerRecovery.accept(reading("Thank you.", logProbability: -1.6), speechSeconds: 0.4) == nil)
        #expect(FillerRecovery.accept(reading("Okay."), speechSeconds: 4) == nil)
    }

    @Test func soundTagsAreNotWords() {
        #expect(FillerRecovery.accept(reading("[LAUGHTER]"), speechSeconds: 1) == nil)
        #expect(FillerRecovery.accept(reading("(laughs) Oh"), speechSeconds: 1) == "Oh")
        #expect(FillerRecovery.accept(reading("*sigh*"), speechSeconds: 1) == nil)
    }
}
