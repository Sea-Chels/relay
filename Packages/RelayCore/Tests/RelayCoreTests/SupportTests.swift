import CryptoKit
import Foundation
import Testing
@testable import RelayCore

@Suite struct SealedCodecTests {
    private let conversation = Conversation(
        createdAt: Date(timeIntervalSince1970: 1_800_000_000),
        utterances: [Utterance(seat: .near, sourceLanguage: .english, sourceText: "secret", spokenAt: .now)]
    )

    @Test func roundTripsWithSameKey() throws {
        let key = SymmetricKey(size: .bits256)
        let sealed = try SealedCodec.seal(conversation, key: key)
        #expect(try SealedCodec.open(Conversation.self, from: sealed, key: key) == conversation)
    }

    @Test func ciphertextDoesNotLeakPlaintext() throws {
        let sealed = try SealedCodec.seal(conversation, key: SymmetricKey(size: .bits256))
        #expect(sealed.range(of: Data("secret".utf8)) == nil)
    }

    @Test func wrongKeyFails() throws {
        let sealed = try SealedCodec.seal(conversation, key: SymmetricKey(size: .bits256))
        #expect(throws: (any Error).self) {
            try SealedCodec.open(Conversation.self, from: sealed, key: SymmetricKey(size: .bits256))
        }
    }

    @Test func tamperingFails() throws {
        let key = SymmetricKey(size: .bits256)
        var sealed = try SealedCodec.seal(conversation, key: key)
        sealed[sealed.count / 2] ^= 0xFF
        #expect(throws: (any Error).self) {
            try SealedCodec.open(Conversation.self, from: sealed, key: key)
        }
    }
}

@Suite struct ReadinessTests {
    @Test func requirementsCoverMicSpeechAndBothDirections() {
        let requirements = Requirement.all(for: [.english, .korean])
        #expect(requirements == [
            .microphone, .speech(.english), .speech(.korean),
            .translation(from: .english, to: .korean), .translation(from: .korean, to: .english),
            .spokenLanguageModel, .speakerModel,
        ])
    }

    @Test func sameLanguageOnBothSeatsNeedsNoTranslation() {
        #expect(Requirement.all(for: [.korean, .korean]) == [.microphone, .speech(.korean), .speakerModel])
    }

    @Test func readyOnlyWhenEveryRequirementIsReady() {
        var report = ReadinessReport(requirements: Requirement.all(for: [.english, .korean]))
        #expect(report.isChecking && !report.isReadyOffline)

        for requirement in report.requirements {
            report.set(.ready, for: requirement)
        }
        #expect(report.isReadyOffline)

        report.set(.needsAction, for: .translation(from: .korean, to: .english))
        #expect(!report.isReadyOffline && !report.isChecking)
    }

    @Test func optionalSpokenLanguageModelNeverBlocksListening() {
        var report = ReadinessReport(requirements: Requirement.all(for: [.english, .korean]))
        for requirement in report.requirements {
            report.set(.ready, for: requirement)
        }
        report.set(.needsAction, for: .spokenLanguageModel)
        report.set(.needsAction, for: .speakerModel)
        #expect(report.isReadyOffline)
        #expect(report.missingDownloads(for: .english).isEmpty)
    }
}

@Suite struct SupportTests {
    @Test func mustThrowsNamedError() {
        #expect(throws: MissingValueError.self) { try must(Int?.none, "answer") }
        #expect((try? must(Int?.some(42), "answer")) == 42)
    }

    @Test func frameCapacityScalesWithSampleRate() {
        #expect(AudioMath.convertedFrameCapacity(inputFrames: 4800, inputRate: 48_000, outputRate: 16_000) == 1600)
        #expect(AudioMath.convertedFrameCapacity(inputFrames: 1, inputRate: 48_000, outputRate: 16_000) == 1)
    }

    @Test func frameCapacityGuardsUnusableInput() {
        #expect(AudioMath.convertedFrameCapacity(inputFrames: 4800, inputRate: 0, outputRate: 16_000) == 0)
        #expect(AudioMath.convertedFrameCapacity(inputFrames: 0, inputRate: 48_000, outputRate: 16_000) == 0)
    }

    @Test func seatLanguagesSubscriptAndOpposite() {
        var languages = SeatLanguages.initial
        languages[.far] = .spanish
        #expect(languages.all == [.english, .spanish])
        #expect(Seat.near.opposite == .far)
    }

    @Test func everyLanguageHasCompleteCatalogEntry() {
        for language in LanguageID.allCases {
            let info = language.info
            #expect(!info.nativeName.isEmpty && !info.speechLocaleID.isEmpty && !info.translationCode.isEmpty)
            #expect(!info.prompts.listening.isEmpty && !info.prompts.needsDownload.isEmpty)
        }
    }
}
