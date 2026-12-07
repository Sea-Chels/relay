import Foundation
import Testing
@testable import RelayCore

/// A voiced sound with a few harmonics, like a vowel, following `pitch(t)` in Hz.
private func voice(seconds: Double, sampleRate: Double = 16_000, pitch: (Double) -> Double) -> [Float] {
    var phase = 0.0
    return (0..<Int(seconds * sampleRate)).map { index in
        phase += 2 * .pi * pitch(Double(index) / sampleRate) / sampleRate
        return Float(0.5 * sin(phase) + 0.25 * sin(2 * phase) + 0.12 * sin(3 * phase))
    }
}

@Suite struct PitchTrackerTests {
    @Test(arguments: [110.0, 180.0, 260.0])
    func findsTheFundamentalNotAHarmonic(hz: Double) throws {
        let samples = voice(seconds: 0.04, sampleRate: 8_000) { _ in hz }
        let found = try #require(PitchTracker.frequency(of: samples[...], sampleRate: 8_000))
        #expect(abs(found - hz) / hz < 0.05)
    }

    @Test func noiseAndSilenceAreNotVoiced() {
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<320).map { _ in Float.random(in: -0.5...0.5, using: &generator) }
        #expect(PitchTracker.frequency(of: noise[...], sampleRate: 8_000) == nil)
        #expect(PitchTracker.frequency(of: [Float](repeating: 0, count: 320)[...], sampleRate: 8_000) == nil)
    }
}

@Suite struct IntonationTests {
    @Test func risingEndingMeasuresAsARise() throws {
        // Flat 160 Hz, then gliding up to 240 Hz over the last 0.3 s: about 7 semitones.
        let samples = voice(seconds: 1.5) { t in t < 1.2 ? 160 : 160 + (t - 1.2) / 0.3 * 80 }
        let rise = try #require(Intonation.finalRise(of: samples, sampleRate: 16_000))
        #expect(rise > QuestionMark.risingSemitones)
    }

    /// A higher voice whose question climbs past 400 Hz must not be read at half its pitch (a false fall).
    @Test func highVoiceRisingPast400HzIsARise() throws {
        let samples = voice(seconds: 1.0) { t in t < 0.75 ? 260 : 260 + (t - 0.75) / 0.25 * 240 }
        let rise = try #require(Intonation.finalRise(of: samples, sampleRate: 16_000))
        #expect(rise > QuestionMark.risingSemitones)
    }

    /// Korean questions often rise only on the last syllable, about 0.2 s.
    @Test func riseOnTheLastSyllableOnlyCounts() throws {
        let samples = voice(seconds: 0.8) { t in t < 0.6 ? 180 : 180 + (t - 0.6) / 0.2 * 100 }
        let rise = try #require(Intonation.finalRise(of: samples, sampleRate: 16_000))
        #expect(rise > QuestionMark.risingSemitones)
    }

    @Test func fallingEndingIsNotARise() throws {
        let samples = voice(seconds: 1.5) { t in t < 1.2 ? 200 : 200 - (t - 1.2) / 0.3 * 60 }
        let rise = try #require(Intonation.finalRise(of: samples, sampleRate: 16_000))
        #expect(rise < 0)
    }

    @Test func trailingSilenceIsIgnored() throws {
        let speech = voice(seconds: 1.5) { t in t < 1.2 ? 160 : 160 + (t - 1.2) / 0.3 * 80 }
        let rise = try #require(Intonation.finalRise(of: speech + [Float](repeating: 0, count: 19_200), sampleRate: 16_000))
        #expect(rise > QuestionMark.risingSemitones)
    }

    /// The rising last syllable is often softer than the rest; it must still count.
    @Test func softerRisingLastSyllableCounts() throws {
        let rising = voice(seconds: 0.8) { t in t < 0.6 ? 220 : 220 + (t - 0.6) / 0.2 * 120 }
        let samples = rising.enumerated().map { index, sample in index >= 9_600 ? sample * 0.1 : sample }
        let rise = try #require(Intonation.finalRise(of: samples, sampleRate: 16_000))
        #expect(rise > QuestionMark.risingSemitones)
    }

    @Test func flatStatementStaysFlat() throws {
        let rise = try #require(Intonation.finalRise(of: voice(seconds: 1.2) { _ in 230 }, sampleRate: 16_000))
        #expect(abs(rise) < 1)
    }

    private func frames(_ pitches: [Double?]) -> [Intonation.Frame] {
        pitches.enumerated().map { Intonation.Frame(time: Double($0.offset) * 0.02, decibels: -20, hz: $0.element) }
    }

    /// From the device: a flat statement whose last frames were misread an octave high (breath, creak).
    @Test func octaveErrorsAtTheEndAreNotARise() throws {
        let pitches: [Double?] = Array(repeating: 230, count: 40) + [460, 455, nil, 470, 230, 228, 465, 462, 230, 232, 726, 230]
        let rise = try #require(Intonation.measure(frames(pitches))?.semitones)
        #expect(rise < QuestionMark.risingSemitones)
    }

    /// From the device: 233 → 109 Hz, a misread an octave low, not a real fall of 13 semitones.
    @Test func octaveLowErrorsFoldBack() throws {
        let pitches: [Double?] = Array(repeating: 233, count: 40) + Array(repeating: 112, count: 12)
        let rise = try #require(Intonation.measure(frames(pitches))?.semitones)
        #expect(abs(rise) < 1)
    }

    @Test func genuineRiseSurvivesCleanup() throws {
        let ending = (0..<12).map { Double?(220 * pow(2, Double($0) / 12 * 7 / 12)) }
        let rise = try #require(Intonation.measure(frames(Array(repeating: 220, count: 40) + ending))?.semitones)
        #expect(rise > QuestionMark.risingSemitones)
    }

    @Test func tooLittleVoiceToJudge() {
        #expect(Intonation.finalRise(of: voice(seconds: 0.1) { _ in 150 }, sampleRate: 16_000) == nil)
        #expect(Intonation.finalRise(of: [], sampleRate: 16_000) == nil)
    }
}

@Suite struct QuestionMarkTests {
    @Test func risingKoreanStatementBecomesAQuestion() {
        #expect(QuestionMark.punctuate("밥 먹었어", language: .korean, finalRise: 5) == "밥 먹었어?")
        #expect(QuestionMark.punctuate("밥 먹었어.", language: .korean, finalRise: 5) == "밥 먹었어?")
        #expect(QuestionMark.punctuate("밥 먹었어.", language: .korean, finalRise: 0.5) == "밥 먹었어.")
        #expect(QuestionMark.punctuate("밥 먹었어.", language: .korean, finalRise: nil) == "밥 먹었어.")
    }

    @Test func englishIgnoresUptalk() {
        #expect(QuestionMark.punctuate("I went to the store.", language: .english, finalRise: 6) == "I went to the store.")
    }

    @Test func spanishGetsBothMarks() {
        #expect(QuestionMark.punctuate("Vienes mañana", language: .spanish, finalRise: 5) == "¿Vienes mañana?")
    }

    @Test func existingQuestionMarkIsKept() {
        #expect(QuestionMark.punctuate("뭐 해?", language: .korean, finalRise: -4) == "뭐 해?")
    }
}

@Suite struct KoreanEndingsTests {
    @Test(arguments: ["어디 갑니까", "학생입니까.", "같이 할까요", "뭐 먹을까", "괜찮나요", "뭐 하냐", "있을까요"])
    func questionOnlyEndings(text: String) {
        #expect(KoreanEndings.isQuestion(text, language: .korean))
        #expect(QuestionMark.punctuate(text, language: .korean, finalRise: nil).hasSuffix("?"))
    }

    @Test(arguments: ["바쁘니까", "바쁘니까요", "그러니까", "아니", "밥 먹었어", "감사합니다", "좋아요", "알았어"])
    func lookAlikesThatAreNotQuestions(text: String) {
        #expect(!KoreanEndings.isQuestion(text, language: .korean))
    }

    @Test func onlyAppliesToKorean() {
        #expect(!KoreanEndings.isQuestion("할까요", language: .mandarin))
    }
}
