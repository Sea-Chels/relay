import Foundation
import Testing
import RelayCore

@Suite struct CorrectionTests {
    private func shared(_ id: UUID = UUID(), phone: String, text: String = "hi") -> SharedUtterance {
        SharedUtterance(
            id: id, phone: phone, speakerName: nil, language: .english, text: text,
            start: .now, end: .now, level: -30
        )
    }

    private func conversation(saying text: String) -> (Conversation, Utterance) {
        var conversation = Conversation(createdAt: .now)
        let said = Utterance(seat: .near, sourceLanguage: .english, sourceText: text, spokenAt: .now)
        conversation.append(said)
        return (conversation, said)
    }

    @Test func correctingReplacesTheTextAndDropsTranslations() {
        var (conversation, said) = conversation(saying: "I need the trained station")
        let key = TranslationKey(utteranceID: said.id, target: .korean)
        conversation.record(TranslationResult(text: "훈련된 역", engine: .apple, quality: .draft), for: key)
        let corrected = conversation.correct(said.id, to: "  I need the train station \n")
        #expect(corrected == "I need the train station")
        #expect(conversation.utterances[0].sourceText == "I need the train station")
        #expect(conversation.utterances[0].translations.isEmpty)
        #expect(conversation.missingTranslations(into: [.korean]).map(\.text) == ["I need the train station"])
    }

    @Test func emptyUnchangedOrUnknownCorrectionsDoNothing() {
        var (conversation, said) = conversation(saying: "Hello")
        let blank = conversation.correct(said.id, to: "   ")
        let same = conversation.correct(said.id, to: "Hello ")
        let unknown = conversation.correct(UUID(), to: "Hi")
        #expect(blank == nil && same == nil && unknown == nil)
        #expect(conversation.utterances[0].sourceText == "Hello")
    }

    @Test func aTranslationStartedBeforeACorrectionIsStale() {
        var (conversation, said) = conversation(saying: "Hello")
        let job = conversation.missingTranslations(into: [.korean])[0]
        #expect(conversation.isCurrent(job))
        conversation.correct(said.id, to: "Hello there")
        #expect(!conversation.isCurrent(job))
        #expect(conversation.isCurrent(conversation.missingTranslations(into: [.korean])[0]))
        conversation.remove([said.id])
        #expect(!conversation.isCurrent(job))
    }

    @Test func onlyThePhoneThatHeardAMessageMayCorrectIt() {
        let correction = Correction(id: UUID(), phone: "A", text: "fixed")
        #expect(correction.isAllowed(owner: "A"))
        #expect(!correction.isAllowed(owner: "B"))
        #expect(!correction.isAllowed(owner: nil))
    }

    @Test func aloneEveryMessageIsEditableLinkedOnlyYourOwn() {
        #expect(Correction.editableSeats(linked: false) == [.near, .far])
        #expect(Correction.editableSeats(linked: true) == [.near])
    }

    @Test func aHostStampsTheSenderOnCorrectionsAndGuestsTrustTheHost() {
        let claimed = PeerMessage.correction(Correction(id: UUID(), phone: "someone else", text: "x"))
        guard case .correction(let stamped) = PeerRouting.accept(claimed, from: "guest", as: .host) else {
            Issue.record("correction dropped")
            return
        }
        #expect(stamped.phone == "guest")
        #expect(PeerRouting.accept(claimed, from: "host", as: .guest) == claimed)
    }

    @Test func correctionsRoundTripAtTheCurrentVersion() throws {
        let message = PeerMessage.correction(Correction(id: UUID(), phone: "A", text: "fixed"))
        #expect(PeerMessage.decode(try message.encoded()) == message)
        #expect(PeerMessage.version == 3)
    }

    @Test func theHeardLogKnowsWhoHeardRecentMessages() {
        var log = HeardLog()
        let first = shared(phone: "A")
        log.record(first)
        #expect(log.phone(of: first.id) == "A")
        #expect(log.contains(first.id))
        for _ in 0..<HeardLog.limit {
            log.record(shared(phone: "B"))
        }
        #expect(log.records.count == HeardLog.limit)
        #expect(log.phone(of: first.id) == nil)
    }

    @Test func sharedMessagesConvertBothWays() {
        var log = HeardLog()
        let mine = shared(phone: "me", text: "Hello")
        log.record(mine)
        let here = Utterance(mine, myPhone: "me")
        #expect(here.seat == .near && here.sourceText == "Hello" && here.spokenAt == mine.end)
        #expect(Utterance(mine, myPhone: "other").seat == .far)
        #expect(log.shared(here, myPhone: "me") == mine)
        let older = Utterance(seat: .far, sourceLanguage: .korean, sourceText: "네", spokenAt: .now)
        let copy = log.shared(older, myPhone: "me")
        #expect(copy.phone == "" && copy.start == older.spokenAt && copy.level == AudioMath.silenceDecibels)
    }
}
