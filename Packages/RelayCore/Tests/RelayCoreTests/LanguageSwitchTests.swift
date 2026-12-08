import Foundation
import Testing
@testable import RelayCore

@Suite struct LanguageSwitchTests {
    /// Words as the phone logged them, "start-end@confidence/letters", with placeholder letters.
    private static func logged(_ log: String) -> [TimedWord] {
        log.split(separator: " ").map { entry in
            let parts = entry.split(whereSeparator: { "-@/".contains($0) }).map { Double($0)! }
            return TimedWord(start: parts[0], end: parts[1], text: " " + String(repeating: "a", count: Int(parts[3])), confidence: parts[2])
        }
    }

    private static func words(_ text: String, from start: TimeInterval, to end: TimeInterval, confidence: Double) -> [TimedWord] {
        let parts = text.split(separator: " ")
        let step = (end - start) / Double(parts.count)
        return parts.enumerated().map { index, part in
            let begins = start + Double(index) * step
            return TimedWord(start: begins, end: begins + step * 0.8, text: (index == 0 ? "" : " ") + part, confidence: confidence)
        }
    }

    // On device: an English question, then a Korean answer with no pause; Korean's recognizer wrote one
    // two-letter word across the lot.
    private static let questionThenAnswer = logged("""
        0.1-0.6@0.00/3 0.6-0.8@0.50/2 0.8-0.9@1.00/6 0.9-1.1@0.85/5 1.1-1.4@0.92/4 1.4-2.0@0.95/9 2.0-2.2@0.98/8 \
        2.3-3.0@0.23/6 3.0-3.6@0.53/6 3.6-5.0@0.07/6
        """)

    @Test func theChangeIsWhereTheFirstRecognizerLosesTrack() throws {
        let change = try #require(LanguageSwitch.find([
            .english: Self.questionThenAnswer, .korean: Self.logged("0.1-4.5@0.85/2"),
        ]))
        #expect(change.at == 2.25)
        #expect(change.before.language == .english)
        #expect(change.before.text.split(separator: " ").count == 7)
    }

    @Test func aChangeIsFoundWhenTheSecondRecognizerWroteNothing() throws {
        // On device: "How much does the card cost?" then a Korean answer; Korean's recognizer wrote nothing.
        let english = Self.logged("""
            0.1-0.5@0.00/3 0.5-0.7@0.49/4 0.7-1.2@1.00/5 1.2-1.3@1.00/5 1.3-1.4@1.00/4 1.4-1.5@1.00/5 1.5-3.0@1.00/6 \
            3.1-3.3@0.14/4 3.3-3.5@0.19/4 3.5-3.7@0.40/7 3.7-4.1@0.21/8 4.1-4.2@0.62/3 4.2-5.0@0.80/6
            """)
        let change = try #require(LanguageSwitch.find([.english: english, .korean: []]))
        #expect(change.at == 3.05)
    }

    @Test func confidentScrapsOverSurerSpeechAreNoChange() {
        // On device, English only: Korean wrote scraps at 0.65 for 1.7 s, then lower, while English was surer throughout.
        #expect(LanguageSwitch.find([
            .korean: Self.logged("0.1-0.7@0.56/3 0.7-0.9@0.80/3 0.9-1.1@0.30/2 1.1-1.4@0.71/3 1.4-1.7@0.69/5 1.7-2.0@0.28/2 2.0-2.9@0.30/4 2.9-4.1@0.40/5"),
            .english: Self.logged("0.3-0.6@0.99/3 0.6-0.8@0.81/6 0.8-1.1@0.99/4 1.1-1.2@0.99/4 1.2-1.5@1.00/10 1.5-1.8@0.95/3 1.8-2.0@0.99/6 2.0-2.3@0.95/8 2.3-3.4@0.88/10"),
        ]) == nil)
    }

    @Test func aSureSentenceThroughoutHasNoChange() {
        let english = Self.words("How are you doing today my friend and I hope you are well", from: 0.2, to: 6, confidence: 0.85)
        #expect(LanguageSwitch.find([.english: english, .korean: Self.words("하우 아유", from: 0.4, to: 5.8, confidence: 0.3)]) == nil)
    }

    @Test func aDipThatRecoversIsNoChange() {
        let english = Self.words("How are you doing today", from: 0.2, to: 2.5, confidence: 0.9)
            + Self.words("um uh", from: 2.6, to: 3.2, confidence: 0.2)
            + Self.words("I hope you are well my friend", from: 3.3, to: 6, confidence: 0.88)
        #expect(LanguageSwitch.find([.english: english]) == nil)
    }

    @Test func aMumbledLastWordIsNoChange() {
        let english = Self.words("How are you doing today my friend", from: 0.2, to: 3, confidence: 0.9)
            + Self.words("yeah", from: 3.1, to: 3.6, confidence: 0.2)
        #expect(LanguageSwitch.find([.english: english]) == nil)
    }

    @Test func aStumbleAtTheStartIsNoChange() {
        // Unsure words first, sure words after: someone finding their words, not two people.
        let english = Self.words("so uh", from: 0.1, to: 1.2, confidence: 0.2)
            + Self.words("where is the nearest station", from: 1.3, to: 3.5, confidence: 0.92)
        #expect(LanguageSwitch.find([.english: english]) == nil)
    }

    @Test func theSecondLanguageIsUsedWhenItsRecognizerCaughtTheWords() throws {
        let korean = Self.words("하우 아유", from: 0.2, to: 2.0, confidence: 0.3) + Self.words("잘 지내요 정말 감사합니다", from: 2.4, to: 5, confidence: 0.84)
        let tail = try #require(LanguageSwitch.tail(korean, after: 2.2, language: .korean))
        #expect(tail.text == "잘 지내요 정말 감사합니다")
        #expect(LanguageSwitch.tail(Self.logged("0.1-4.5@0.85/2"), after: 2.25, language: .korean) == nil, "one word straddling the change")
        #expect(LanguageSwitch.tail([], after: 2.25, language: .korean) == nil)
        #expect(LanguageSwitch.tail(Self.words("하우 아유 투데이", from: 2.4, to: 5, confidence: 0.4), after: 2.2, language: .korean) == nil)
    }

    @Test func theSoundMustConfirmBothSides() {
        let change = LanguageSwitch.Change(at: 2, before: Hypothesis(language: .english, text: "Hello there", confidence: 0.9))
        let english: [LanguageID: Double] = [.english: 0.98, .korean: 0.02]
        #expect(LanguageSwitch.confirmed(before: english, after: [.korean: 0.93, .english: 0.07], change: change) == .korean)
        #expect(LanguageSwitch.confirmed(before: english, after: [.korean: 0.6, .english: 0.4], change: change) == nil)
        #expect(LanguageSwitch.confirmed(before: english, after: english, change: change) == nil, "same language, just mumbled")
        // On device, English only: Korean's recognizer wrote confident scraps over the first second.
        let scraps = LanguageSwitch.Change(at: 1.2, before: Hypothesis(language: .korean, text: "아아", confidence: 0.8))
        #expect(LanguageSwitch.confirmed(before: english, after: english, change: scraps) == nil)
        #expect(LanguageSwitch.confirmed(before: [.english: 0.6, .korean: 0.4], after: [.korean: 0.95], change: change) == nil)
    }
}
