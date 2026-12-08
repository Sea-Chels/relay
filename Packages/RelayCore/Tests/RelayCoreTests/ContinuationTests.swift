import Foundation
import Testing
@testable import RelayCore

@Suite struct ContinuationTests {
    @Test(arguments: [
        (LanguageID.english, "I went to the market.", "and bought some apples.", "I went to the market and bought some apples."),
        (.english, "Hello.", "How are you?", "Hello. How are you?"),
        (.english, "Is it far?", "maybe not.", "Is it far? maybe not."),
        (.korean, "어제 시장에 가서.", "사과를 샀어요.", "어제 시장에 가서. 사과를 샀어요."),
        (.mandarin, "我昨天去了市场。", "买了苹果。", "我昨天去了市场。买了苹果。"),
        (.spanish, "Fui al mercado.", "y compré manzanas.", "Fui al mercado y compré manzanas."),
        (.english, "", "and then.", "and then."),
        (.english, "Okay.", "  ", "Okay."),
    ])
    func joinsTwoPartsAsOneSentence(language: LanguageID, first: String, rest: String, joined: String) {
        #expect(Continuation.join(first, rest, language: language) == joined)
    }

    private func message(_ text: String, _ language: LanguageID = .english, at time: Date) -> Utterance {
        Utterance(seat: .near, sourceLanguage: language, sourceText: text, spokenAt: time)
    }

    @Test func joinsOnlyARecentShortMessageInTheSameLanguage() {
        let now = Date(timeIntervalSince1970: 1_000)
        let previous = message("I went to the market.", at: now)
        #expect(Continuation.joins(previous, rest: "and then", language: .english, at: now.addingTimeInterval(0.5)))
        #expect(!Continuation.joins(nil, rest: "and then", language: .english, at: now))
        #expect(!Continuation.joins(previous, rest: "그리고", language: .korean, at: now), "another language is someone else")
        #expect(!Continuation.joins(previous, rest: "and then", language: .english, at: now.addingTimeInterval(4)))
        let long = String(repeating: "word ", count: 60)
        #expect(!Continuation.joins(previous, rest: long, language: .english, at: now), "a monologue starts a new bubble")
    }

    @Test func confidenceIsWeightedByLength() {
        #expect(Continuation.confidence(0.9, 30, 0.6, 10) == (0.9 * 30 + 0.6 * 10) / 40)
        #expect(Continuation.confidence(nil, 30, 0.6, 10) == 0.6)
        #expect(Continuation.confidence(0.9, 30, nil, 10) == 0.9)
        #expect(Continuation.confidence(nil, 0, nil, 0) == nil)
    }

    @Test func extendingJoinsTextAndDropsTranslations() {
        let first = Utterance(
            seat: .near, sourceLanguage: .english, sourceText: "I went to the market.", spokenAt: .now,
            translations: [.korean: TranslationResult(text: "시장에 갔어요.", engine: .apple, quality: .draft)], confidence: 0.9
        )
        var conversation = Conversation(createdAt: .now, utterances: [first])
        let end = first.spokenAt.addingTimeInterval(4)
        let joined = conversation.extend(first.id, with: "and bought apples.", confidence: 0.8, endedAt: end)
        #expect(joined == "I went to the market and bought apples.")
        #expect(conversation.utterances[0].translations.isEmpty, "translated again as a whole")
        #expect(conversation.utterances[0].spokenAt == end, "a third part is timed from the second")
        #expect(conversation.missingTranslations(into: [.korean]).map(\.text) == ["I went to the market and bought apples."])
        #expect(conversation.extend(UUID(), with: "x", confidence: nil, endedAt: end) == nil)
    }

    @Test func theGateSaysWhetherTalkWentOn() {
        var gate = SpeechGate()
        let step = 0.02
        func run(_ level: Float, _ seconds: Double) -> [VoiceActivityDetector.Event] {
            (0..<Int((seconds / step).rounded())).compactMap { _ in gate.process(level: level, duration: step) }
        }
        _ = run(-65, 1)
        _ = run(-25, 2)
        #expect(run(-65, 1.5) == [.ended])
        #expect(!gate.endedMidTalk, "a real pause")
        _ = run(-25, 5.5)
        #expect(run(-65, 0.4) == [.ended])
        #expect(gate.endedMidTalk, "a breath after five seconds")
        _ = run(-25, 1)
        gate.hold()
        #expect(gate.release() == .ended)
        #expect(!gate.endedMidTalk, "letting go ends the thought")
    }
}
