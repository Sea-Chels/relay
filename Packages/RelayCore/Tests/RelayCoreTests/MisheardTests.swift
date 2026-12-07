import Foundation
import Testing
import RelayCore

@Suite struct MisheardTests {
    /// Values from the calibration clips (docs/benchmarks/misheard-messages.md).
    @Test func flagsOnlyBelowTheCutoff() {
        #expect(Misheard.isLikely(confidence: 0.47))
        #expect(Misheard.isLikely(confidence: 0.845))
        #expect(!Misheard.isLikely(confidence: 0.85))
        #expect(!Misheard.isLikely(confidence: 0.97))
        #expect(!Misheard.isLikely(confidence: nil))
    }

    @Test func everyReaderSeesTheMarker() {
        var conversation = Conversation(createdAt: .now)
        conversation.append(Utterance(seat: .far, sourceLanguage: .korean, sourceText: "오늘 좋아줘서 정말 고마워.", spokenAt: .now, confidence: 0.78))
        conversation.append(Utterance(seat: .near, sourceLanguage: .english, sourceText: "Thanks.", spokenAt: .now, confidence: 0.97))
        for reader in [LanguageID.korean, .english] {
            #expect(conversation.transcript(for: reader, failed: []).map(\.mayBeMisheard) == [true, false])
        }
    }

    @Test func correctingClearsTheMarker() {
        var conversation = Conversation(createdAt: .now)
        let heard = Utterance(seat: .near, sourceLanguage: .english, sourceText: "Where is the nearest travel station?", spokenAt: .now, confidence: 0.6)
        conversation.append(heard)
        let fixed = conversation.correct(heard.id, to: "Where is the nearest subway station?")
        #expect(fixed != nil)
        #expect(conversation.utterances[0].mayBeMisheard == false)
    }

    @Test func savedConversationsWithoutConfidenceStillLoad() throws {
        let old = #"{"id":"6F1C1E52-6B4C-4C47-9C47-0D7E7E2F1A10","seat":"near","sourceLanguage":"en","sourceText":"Hi","spokenAt":0,"translations":{}}"#
        let utterance = try JSONDecoder().decode(Utterance.self, from: Data(old.utf8))
        #expect(utterance.confidence == nil)
        #expect(!utterance.mayBeMisheard)
    }

    @Test func everyLanguageHasTheMarker() {
        for language in LanguageID.allCases {
            #expect(!language.info.prompts.mayBeMisheard.isEmpty)
            #expect(!language.info.prompts.fix.isEmpty)
        }
    }
}
