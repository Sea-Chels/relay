import Foundation
import Testing
@testable import RelayCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func korean(_ text: String) -> Utterance {
    Utterance(seat: .far, sourceLanguage: .korean, sourceText: text, spokenAt: t0)
}

private func english(_ text: String) -> Utterance {
    Utterance(seat: .near, sourceLanguage: .english, sourceText: text, spokenAt: t0)
}

private func draft(_ text: String) -> TranslationResult {
    TranslationResult(text: text, engine: .apple, quality: .draft)
}

@Suite struct ConversationTests {
    @Test func missingTranslationsSkipsSourceLanguageAndDoneWork() {
        var conversation = Conversation(createdAt: t0)
        let hello = english("Hello")
        let annyeong = korean("안녕하세요")
        conversation.append(hello)
        conversation.append(annyeong)
        conversation.record(draft("Hello"), for: TranslationKey(utteranceID: annyeong.id, target: .english))

        let jobs = conversation.missingTranslations(into: [.english, .korean])

        #expect(jobs.map(\.key) == [TranslationKey(utteranceID: hello.id, target: .korean)])
        #expect(jobs.first?.source == .english)
        #expect(jobs.first?.text == "Hello")
    }

    @Test func missingTranslationsCoversEveryNewTarget() {
        var conversation = Conversation(createdAt: t0)
        conversation.append(english("Hi"))

        let targets = conversation.missingTranslations(into: [.korean, .spanish, .english]).map(\.target)

        #expect(targets == [.spanish, .korean].sorted { $0.rawValue < $1.rawValue })
    }

    @Test func recordIgnoresUnknownUtterance() {
        var conversation = Conversation(createdAt: t0)
        let recorded = conversation.record(draft("x"), for: TranslationKey(utteranceID: UUID(), target: .korean))
        #expect(!recorded)
    }

    @Test func transcriptShowsEachReaderTheirLanguage() {
        var conversation = Conversation(createdAt: t0)
        let hello = english("Hello")
        conversation.append(hello)
        conversation.record(draft("안녕하세요"), for: TranslationKey(utteranceID: hello.id, target: .korean))

        let englishLine = conversation.transcript(for: .english, failed: [])[0]
        let koreanLine = conversation.transcript(for: .korean, failed: [])[0]

        #expect(englishLine.kind == .original && englishLine.text == "Hello" && englishLine.sourceText == nil)
        #expect(koreanLine.kind == .translated(.draft) && koreanLine.text == "안녕하세요")
        #expect(koreanLine.sourceText == "Hello")
    }

    @Test func transcriptMarksPendingAndFailed() {
        var conversation = Conversation(createdAt: t0)
        let hello = english("Hello")
        conversation.append(hello)
        let key = TranslationKey(utteranceID: hello.id, target: .korean)

        #expect(conversation.transcript(for: .korean, failed: [])[0].kind == .pending)
        #expect(conversation.transcript(for: .korean, failed: [key])[0].kind == .failed)
        #expect(conversation.transcript(for: .korean, failed: [key])[0].text == "Hello")
    }

    @Test func roundTripsThroughJSONWithLanguageKeyedTranslations() throws {
        var conversation = Conversation(createdAt: t0)
        let hello = english("Hello")
        conversation.append(hello)
        conversation.record(draft("안녕하세요"), for: TranslationKey(utteranceID: hello.id, target: .korean))

        let data = try JSONEncoder().encode(conversation)
        let json = try #require(String(data: data, encoding: .utf8))

        #expect(json.contains("\"ko\""))
        #expect(try JSONDecoder().decode(Conversation.self, from: data) == conversation)
    }
}
