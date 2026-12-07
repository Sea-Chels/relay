import Foundation
import Testing
import RelayCore

@Suite struct ShowThemTests {
    private let seats = SeatLanguages(near: .english, far: .korean)

    @Test func showsTheMessageInTheOtherPersonsLanguage() {
        #expect(ShowThem.language(for: .near, seats: seats, linked: false) == .korean)
        #expect(ShowThem.language(for: .far, seats: seats, linked: false) == .english)
    }

    @Test func isOffWhenPhonesAreLinked() {
        #expect(ShowThem.language(for: .near, seats: seats, linked: true) == nil)
    }

    @Test func aLineLooksUpOneMessageAsItsReaderSeesIt() {
        var conversation = Conversation(createdAt: .now)
        let said = Utterance(seat: .near, sourceLanguage: .english, sourceText: "Hello", spokenAt: .now)
        conversation.append(said)
        let pending = conversation.line(for: said.id, reader: .korean, failed: [])
        #expect(pending?.kind == .pending && pending?.text == "Hello")
        let key = TranslationKey(utteranceID: said.id, target: .korean)
        #expect(conversation.line(for: said.id, reader: .korean, failed: [key])?.kind == .failed)
        _ = conversation.record(TranslationResult(text: "안녕하세요", engine: .apple, quality: .draft), for: key)
        #expect(conversation.line(for: said.id, reader: .korean, failed: [])?.text == "안녕하세요")
        #expect(conversation.line(for: said.id, reader: .english, failed: [])?.kind == .original)
        #expect(conversation.line(for: UUID(), reader: .korean, failed: []) == nil)
    }
}
