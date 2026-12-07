import Foundation
import Testing
@testable import RelayCore

@Suite struct NameTests {
    @Test func namesAreCleaned() {
        #expect(AppSettings.cleanName("  Chel \n Smith ") == "Chel Smith")
        #expect(AppSettings.cleanName(String(repeating: "a", count: 50)).count == AppSettings.maximumNameLength)
        #expect(AppSettings.cleanName("   ") == "")
    }

    @Test func nameRoundTripsAndOldSettingsDecode() throws {
        var settings = AppSettings()
        settings.name = "Aaron"
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).name == "Aaron")
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"retention":"forever"}"#.utf8)).name == "")
    }

    private func line(_ name: String?, at seconds: TimeInterval = 0) -> Utterance {
        Utterance(seat: .near, sourceLanguage: .english, sourceText: "x",
                  spokenAt: Date(timeIntervalSince1970: seconds), speakerName: name)
    }

    @Test func namesShowOnlyWithTwoOrMorePeople() {
        let alone = Conversation(createdAt: .now, utterances: [line("Chel"), line("Chel"), line(nil)])
        #expect(!alone.showsSpeakerNames)
        #expect(alone.transcript(for: .english, failed: []).allSatisfy { $0.speakerName == nil })

        let together = Conversation(createdAt: .now, utterances: [line("Chel"), line("Aaron")])
        #expect(together.transcript(for: .english, failed: []).map(\.speakerName) == ["Chel", "Aaron"])
    }

    @Test func lateArrivalsSlotInBySpokenTime() {
        var conversation = Conversation(createdAt: .now)
        conversation.append(line("Chel", at: 10))
        conversation.append(line("Chel", at: 30))
        conversation.append(line("Aaron", at: 20))
        #expect(conversation.utterances.map(\.spokenAt.timeIntervalSince1970) == [10, 20, 30])
        conversation.remove([conversation.utterances[1].id])
        #expect(conversation.utterances.map(\.speakerName) == ["Chel", "Chel"])
    }

    @Test func messagesSavedBeforeNamesDecode() throws {
        let saved = try JSONEncoder().encode(line(nil))
        #expect(try JSONDecoder().decode(Utterance.self, from: saved).speakerName == nil)
    }
}

@Suite struct PeerProtocolTests {
    private let shared = SharedUtterance(
        id: UUID(), phone: "p2", speakerName: "Aaron", language: .korean, text: "안녕하세요",
        start: Date(timeIntervalSince1970: 100), end: Date(timeIntervalSince1970: 102), level: -24
    )

    @Test func messagesRoundTrip() throws {
        for message in [
            PeerMessage.hello(Participant(phone: "p1", name: "Chel", language: .english)),
            .left(phone: "p1"),
            .declined,
            .conversation(id: UUID(), createdAt: Date(timeIntervalSince1970: 5), history: [shared]),
            .utterance(shared),
        ] {
            #expect(PeerMessage.decode(try message.encoded()) == message)
        }
    }

    @Test func garbageAndOtherVersionsAreDropped() throws {
        #expect(PeerMessage.decode(Data("nope".utf8)) == nil)
        let json = String(decoding: try PeerMessage.hello(Participant(phone: "p1", name: "A", language: .english)).encoded(), as: UTF8.self)
        let future = json.replacingOccurrences(of: #""version":\#(PeerMessage.version)"#, with: #""version":99"#)
        #expect(future != json)
        #expect(PeerMessage.decode(Data(future.utf8)) == nil)
    }

    @Test func joinCodesAreReadableAndParseForgivingly() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let code = JoinCode.generate(using: &generator)
            #expect(code.count == JoinCode.length && JoinCode.parse(code) == code)
            #expect(!code.contains { "0O1IL".contains($0) })
        }
        #expect(JoinCode.parse("relay-join:K7M2QX") == "K7M2QX")
        #expect(JoinCode.parse(" k7m-2qx ") == "K7M2QX")
        #expect(JoinCode.parse("K7M2Q") == nil)
        #expect(JoinCode.parse("K7M2Q0") == nil)
        #expect(JoinCode.parse("https://example.com") == nil)
    }

    @Test func joinLinksCarryTheCodeAndNothingElseOpensOne() {
        #expect(JoinCode.link(for: "K7M2QX") == "relay-chat://join/K7M2QX")
        #expect(JoinCode.parseLink("relay-chat://join/K7M2QX") == "K7M2QX")
        #expect(JoinCode.parseLink("RELAY-CHAT://JOIN/k7m2qx") == "K7M2QX", "schemes and hosts ignore case")
        #expect(JoinCode.parse("relay-chat://join/K7M2QX") == "K7M2QX", "scanned or pasted links parse too")
        #expect(JoinCode.parseLink("K7M2QX") == nil, "a bare code isn't a link")
        #expect(JoinCode.parseLink("relay-chat://join/K7M2Q") == nil)
        #expect(JoinCode.parseLink("relay-chat://other/K7M2QX") == nil)
        #expect(JoinCode.parseLink("relay-chat://join/K7M2QX/extra") == nil)
        #expect(JoinCode.parseLink("https://example.com/relay-chat://join/K7M2QX") == nil)
    }
}

@Suite struct CrossTalkTests {
    private func heard(_ phone: String, _ start: TimeInterval, _ end: TimeInterval, level: Float) -> CrossTalk.Heard {
        CrossTalk.Heard(id: UUID(), phone: phone, start: Date(timeIntervalSince1970: start),
                        end: Date(timeIntervalSince1970: end), level: level)
    }

    @Test func quieterCopyOfTheSameSpeechIsHidden() {
        let mine = heard("chel", 10, 13, level: -20)
        let overheard = heard("aaron", 10.2, 13.1, level: -34)
        #expect(CrossTalk.duplicates(in: [overheard, mine]) == [overheard.id])
    }

    /// Two people talking at once, each into their own phone: similar levels, so both stay.
    @Test func similarLevelsKeepBoth() {
        #expect(CrossTalk.duplicates(in: [heard("chel", 10, 13, level: -20), heard("aaron", 11, 14, level: -23)]).isEmpty)
    }

    @Test func separateTurnsAndSamePhoneAreNeverDuplicates() {
        let turns = [heard("chel", 10, 13, level: -20), heard("aaron", 13.5, 16, level: -40)]
        #expect(CrossTalk.duplicates(in: turns).isEmpty)
        let samePhone = [heard("chel", 10, 13, level: -20), heard("chel", 12, 15, level: -40)]
        #expect(CrossTalk.duplicates(in: samePhone).isEmpty)
    }

    @Test func briefOverlapAtATurnChangeIsNotACopy() {
        #expect(CrossTalk.duplicates(in: [heard("chel", 10, 13, level: -20), heard("aaron", 12.8, 16, level: -38)]).isEmpty)
    }

    @Test func sharedMessagesCompareByTheirOwnPhone() {
        let shared = SharedUtterance(id: UUID(), phone: "p2", speakerName: nil, language: .korean, text: "x",
                                     start: .now, end: .now.addingTimeInterval(2), level: -30)
        #expect(CrossTalk.Heard(shared).phone == "p2" && CrossTalk.Heard(shared).id == shared.id)
    }

    @Test func threePhonesKeepOnlyTheLoudest() {
        let speaker = heard("min", 5, 8, level: -18)
        let near = heard("chel", 5.1, 8, level: -30)
        let far = heard("aaron", 5, 7.9, level: -40)
        #expect(CrossTalk.duplicates(in: [far, near, speaker]) == [near.id, far.id])
    }
}

@Suite struct SpeechLevelTests {
    @Test func silencePaddingDoesNotLowerTheLevel() {
        let talk = (0..<16_000).map { Float(sin(Double($0) * 0.1)) * 0.1 }
        let padded = [Float](repeating: 0, count: 16_000) + talk + [Float](repeating: 0, count: 16_000)
        let level = AudioMath.speechLevel(of: padded, sampleRate: 16_000)
        #expect(abs(level - AudioMath.speechLevel(of: talk, sampleRate: 16_000)) < 0.5)
        #expect(level > AudioMath.rmsDecibels(of: padded) + 3)
    }

    @Test func fartherIsQuieter() {
        let near = (0..<8_000).map { Float(sin(Double($0) * 0.1)) * 0.2 }
        let far = near.map { $0 * 0.1 }
        let difference = AudioMath.speechLevel(of: near, sampleRate: 16_000) - AudioMath.speechLevel(of: far, sampleRate: 16_000)
        #expect(abs(difference - 20) < 0.1)
    }
}

@Suite struct PeerRoutingTests {
    private let participant = Participant(phone: "claimed", name: "Aaron", language: .korean)
    private let shared = SharedUtterance(
        id: UUID(), phone: "claimed", speakerName: "Aaron", language: .korean, text: "안녕",
        start: .distantPast, end: .distantPast, level: -20
    )

    @Test func hostDropsWhatOnlyAHostMaySay() {
        for message: PeerMessage in [
            .declined, .left(phone: "someone"), .conversation(id: UUID(), createdAt: .now, history: []),
        ] {
            #expect(PeerRouting.accept(message, from: "guest", as: .host) == nil)
        }
    }

    @Test func hostStampsTheRealSenderOnIntroductionsAndMessages() {
        #expect(PeerRouting.accept(.hello(participant), from: "guest", as: .host)
            == .hello(Participant(phone: "guest", name: "Aaron", language: .korean)))
        guard case .utterance(let stamped) = PeerRouting.accept(.utterance(shared), from: "guest", as: .host) else {
            Issue.record("message dropped")
            return
        }
        #expect(stamped.phone == "guest")
        #expect(stamped.id == shared.id && stamped.text == shared.text && stamped.level == shared.level)
    }

    @Test func guestTrustsItsHost() {
        let messages: [PeerMessage] = [
            .declined, .left(phone: "p"), .hello(participant), .utterance(shared),
            .conversation(id: UUID(), createdAt: .now, history: [shared]),
        ]
        for message in messages {
            #expect(PeerRouting.accept(message, from: "host", as: .guest) == message)
        }
    }
}

@Suite struct LocalClockTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func message(endingAt end: Date) -> SharedUtterance {
        SharedUtterance(
            id: UUID(), phone: "p", speakerName: nil, language: .english, text: "hi",
            start: end.addingTimeInterval(-3), end: end, level: -20
        )
    }

    @Test func aMessageFromAFastClockIsMovedToNow() {
        let fixed = message(endingAt: now.addingTimeInterval(3600)).onLocalClock(receivedAt: now, allowedDelay: 10)
        #expect(fixed.end == now && fixed.start == now.addingTimeInterval(-3))
    }

    @Test func aMessageFromASlowClockIsMovedToNow() {
        let fixed = message(endingAt: now.addingTimeInterval(-3600)).onLocalClock(receivedAt: now, allowedDelay: 10)
        #expect(fixed.end == now && fixed.start == now.addingTimeInterval(-3))
    }

    @Test func aMessageWithinTheAllowanceKeepsItsTimes() {
        let original = message(endingAt: now.addingTimeInterval(-4))
        #expect(original.onLocalClock(receivedAt: now, allowedDelay: 10) == original)
    }

    @Test func historyIsOnlyCorrectedOutOfTheFuture() {
        let old = message(endingAt: now.addingTimeInterval(-86_400))
        #expect(old.onLocalClock(receivedAt: now, allowedDelay: .infinity) == old)
        let ahead = message(endingAt: now.addingTimeInterval(60)).onLocalClock(receivedAt: now, allowedDelay: .infinity)
        #expect(ahead.end == now)
    }
}
