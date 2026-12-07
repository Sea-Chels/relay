import Foundation
import Testing
@testable import RelayCore

@Suite struct SpeakerAttributionTests {
    @Test func joinLeavesSilenceBetweenClips() {
        let (audio, spans) = SpeakerAttribution.join([[1, 1], [2, 2, 2]], sampleRate: 4)
        #expect(audio == [1, 1, 0, 0, 2, 2, 2, 0, 0])
        #expect(spans == [0...0.5, 1...1.75])
    }

    @Test func mainSpeakerIsWhoeverTalkedLongestInTheMessage() {
        let segments = [
            SpeakerSpan(speaker: 0, start: 0, end: 2.2),
            SpeakerSpan(speaker: 1, start: 2.2, end: 4),
            SpeakerSpan(speaker: 2, start: 5, end: 6),
        ]
        #expect(SpeakerAttribution.mainSpeaker(in: 0...3, segments: segments) == 0)
        #expect(SpeakerAttribution.mainSpeaker(in: 1...4, segments: segments) == 1)
        #expect(SpeakerAttribution.mainSpeaker(in: 4.2...4.8, segments: segments) == nil)
    }

    @Test func firstRunNumbersVoicesInOrderOfAppearance() {
        let ids = (0..<4).map { _ in UUID() }
        var next = 1
        let numbers = SpeakerAttribution.stableNumbers(
            clusters: [(ids[0], 7), (ids[1], 3), (ids[2], 7), (ids[3], 5)], previous: [:], nextNumber: &next
        )
        #expect(ids.map { numbers[$0] } == [1, 2, 1, 3])
        #expect(next == 4)
    }

    /// The diarizer renumbers its clusters on every run; the numbers on screen must not jump.
    @Test func laterRunsKeepNumbersDespiteReshuffledClusters() {
        let ids = (0..<5).map { _ in UUID() }
        let previous = [ids[0]: 1, ids[1]: 2, ids[2]: 1, ids[3]: 3]
        var next = 4
        let numbers = SpeakerAttribution.stableNumbers(
            clusters: [(ids[0], 0), (ids[1], 2), (ids[2], 0), (ids[3], 1), (ids[4], 3)],
            previous: previous, nextNumber: &next
        )
        #expect(ids.map { numbers[$0] } == [1, 2, 1, 3, 4])
        #expect(next == 5)
    }

    /// More context can show two "voices" were one person: the merged messages take the majority number.
    @Test func mergedVoicesTakeTheMajorityNumber() {
        let ids = (0..<3).map { _ in UUID() }
        var next = 3
        let numbers = SpeakerAttribution.stableNumbers(
            clusters: [(ids[0], 0), (ids[1], 0), (ids[2], 0)],
            previous: [ids[0]: 1, ids[1]: 2, ids[2]: 1], nextNumber: &next
        )
        #expect(ids.map { numbers[$0] } == [1, 1, 1])
        #expect(next == 3)
    }

    @Test func resumedConversationNumbersAfterItsOldVoices() {
        let id = UUID()
        var next = Conversation(createdAt: .now, utterances: [
            Utterance(seat: .far, sourceLanguage: .korean, sourceText: "x", spokenAt: .now, speaker: 3),
        ]).nextSpeaker
        #expect(SpeakerAttribution.stableNumbers(clusters: [(id, 0)], previous: [:], nextNumber: &next)[id] == 4)
    }

    @Test func setSpeakersRelabelsOnlyKnownMessages() {
        var conversation = Conversation(createdAt: .now, utterances: [
            Utterance(seat: .far, sourceLanguage: .korean, sourceText: "x", spokenAt: .now, speaker: 1),
        ])
        let id = conversation.utterances[0].id
        conversation.setSpeakers([id: 2, UUID(): 5])
        #expect(conversation.utterances.map(\.speaker) == [2])
    }
}

@Suite struct SpeakerTagTests {
    private func line(_ language: LanguageID, _ speaker: Int?) -> Utterance {
        Utterance(seat: language == .english ? .near : .far, sourceLanguage: language, sourceText: "x",
                  spokenAt: .now, speaker: speaker)
    }

    @Test func oneVoicePerLanguageShowsNoTags() {
        let conversation = Conversation(createdAt: .now, utterances: [line(.english, 1), line(.korean, 2), line(.korean, 2)])
        #expect(conversation.speakerTags.isEmpty)
    }

    @Test func tagsNumberVoicesPerLanguageInOrderOfAppearance() {
        let utterances = [line(.english, 1), line(.korean, 3), line(.korean, 2), line(.korean, 3), line(.korean, nil)]
        let conversation = Conversation(createdAt: .now, utterances: utterances)
        let tags = conversation.speakerTags
        #expect(tags[utterances[0].id] == nil)
        #expect(tags[utterances[1].id] == 1 && tags[utterances[2].id] == 2 && tags[utterances[3].id] == 1)
        #expect(tags[utterances[4].id] == nil)
        #expect(conversation.transcript(for: .english, failed: []).map(\.speakerTag) == [nil, 1, 2, 1, nil])
        #expect(conversation.nextSpeaker == 4)
    }

    @Test func messagesSavedBeforeSpeakersDecode() throws {
        let saved = try JSONEncoder().encode(line(.korean, 2))
        var json = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        json.removeValue(forKey: "speaker")
        let old = try JSONDecoder().decode(Utterance.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.speaker == nil)
    }
}
