import Foundation
import Testing
@testable import RelayCore

@Suite struct HandoverTests {
    private static let rate = 16_000.0

    private static func tone(_ seconds: Double, level: Float) -> [Float] {
        (0..<Int(seconds * rate)).map { level * sin(Float($0) * 0.3) }
    }

    @Test func theQuietestMomentIsTheGapBetweenVoices() throws {
        let samples = Self.tone(1.0, level: 0.3) + Self.tone(0.1, level: 0.005) + Self.tone(1.0, level: 0.25)
        let index = try #require(AudioMath.quietestMoment(in: samples, sampleRate: Self.rate, from: 0.5, to: 1.6))
        #expect(abs(Double(index) / Self.rate - 1.05) < 0.04)
    }

    @Test func onlyTheSearchedStretchCounts() throws {
        let samples = Self.tone(0.1, level: 0) + Self.tone(1.0, level: 0.3) + Self.tone(0.1, level: 0.01) + Self.tone(1, level: 0.3)
        let index = try #require(AudioMath.quietestMoment(in: samples, sampleRate: Self.rate, from: 0.5, to: 2))
        #expect(Double(index) / Self.rate > 1.0, "the silence at the start is outside the stretch")
        #expect(AudioMath.quietestMoment(in: [0, 0], sampleRate: Self.rate, from: 0, to: 1) == nil)
        #expect(AudioMath.quietestMoment(in: samples, sampleRate: Self.rate, from: 3, to: 4) == nil)
    }

    @Test(arguments: [
        "이곳은 이곳은 이곳은 이곳은 이곳은 이곳은",
        "그럼 또 다음 영상은 또 다음 영상은 또 다음 영상은 또 다음 영상은",
        "Okay. Thank you, thank you. Thank you! Thank you. Thank you.",
    ])
    func whisperLoopsAreCaught(_ text: String) {
        #expect(TranscriptText.loops(text))
    }

    @Test(arguments: [
        "네, 네, 네 알겠습니다",
        "아니에요, 걸어서 5분 정도 걸려요.",
        "Very very very good",
        "no no no no",
    ])
    func ordinarySpeechIsNotALoop(_ text: String) {
        #expect(!TranscriptText.loops(text))
    }

    @Test func aLoopingReadingIsRejected() {
        let looping = WhisperReading(text: "이렇게 이렇게 이렇게 이렇게 이렇게 이렇게 이렇게 이렇게", noSpeechProbability: 0, averageLogProbability: -0.2)
        #expect(WhisperFallback.accept(looping, speechSeconds: 2) == nil)
        let fine = WhisperReading(text: "카드는 3천 원이에요.", noSpeechProbability: 0, averageLogProbability: -0.2)
        #expect(WhisperFallback.accept(fine, speechSeconds: 2) == "카드는 3천 원이에요.")
    }
}
