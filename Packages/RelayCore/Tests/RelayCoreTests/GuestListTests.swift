import Foundation
import Testing
@testable import RelayCore

@Suite struct GuestListTests {
    private let mina = Participant(phone: "claimed", name: "Mina", language: .korean)

    @Test func anIntroductionBecomesOneRequestUnderItsRealID() {
        var list = GuestList()
        let first = list.asked(.hello(mina), from: "phone-a")
        #expect(first == Participant(phone: "phone-a", name: "Mina", language: .korean))
        let renamed = list.asked(.hello(Participant(phone: "x", name: "Mina K", language: .korean)), from: "phone-a")
        #expect(renamed == nil, "a repeat updates the request without asking the owner again")
        #expect(list.requests.map(\.name) == ["Mina K"])
    }

    @Test func onlyIntroductionsCountAsRequests() {
        var list = GuestList()
        let shared = SharedUtterance(
            id: UUID(), phone: "phone-a", speakerName: nil, language: .korean, text: "hi",
            start: .distantPast, end: .distantPast, level: 0
        )
        for message: PeerMessage in [.declined, .left(phone: "p"), .utterance(shared)] {
            let request = list.asked(message, from: "phone-a")
            #expect(request == nil)
        }
        #expect(list.requests.isEmpty)
    }

    @Test func allowingLetsInOnlySomeoneWhoAsked() {
        var list = GuestList()
        let unasked = list.allow("phone-a")
        _ = list.asked(.hello(mina), from: "phone-a")
        let allowed = list.allow("phone-a")
        let again = list.asked(.hello(mina), from: "phone-a")
        #expect(unasked == nil)
        #expect(allowed?.phone == "phone-a")
        #expect(list.isAdmitted("phone-a") && list.requests.isEmpty)
        #expect(again == nil, "someone already in can't ask again")
    }

    @Test func aDeclinedPhoneIsIgnoredUntilItDisconnects() {
        var list = GuestList()
        _ = list.asked(.hello(mina), from: "phone-a")
        let declined = list.decline("phone-a")
        let declinedTwice = list.decline("phone-a")
        let whileRefused = list.asked(.hello(mina), from: "phone-a")
        #expect(declined && !declinedTwice)
        #expect(whileRefused == nil)
        #expect(list.requests.isEmpty && !list.isAdmitted("phone-a"))
        let wasIn = list.disconnected("phone-a")
        let afterReconnect = list.asked(.hello(mina), from: "phone-a")
        #expect(!wasIn, "it was never in")
        #expect(afterReconnect != nil)
    }

    @Test func disconnectingTellsWhetherAGuestLeft() {
        var list = GuestList()
        _ = list.asked(.hello(mina), from: "phone-a")
        _ = list.allow("phone-a")
        _ = list.asked(.hello(mina), from: "phone-b")
        let guestLeft = list.disconnected("phone-a")
        let requesterLeft = list.disconnected("phone-b")
        #expect(guestLeft && !requesterLeft)
        #expect(list.admitted.isEmpty && list.requests.isEmpty)
    }

    @Test func aGuestTrustsItsHost() {
        var list = GuestList()
        list.trustHost("host")
        #expect(list.isAdmitted("host"))
    }
}

@Suite struct SpeakerNameTests {
    @Test func namesOnlyMessagesSaidWhileLinked() {
        var settings = AppSettings()
        #expect(settings.speakerName(linked: true) == nil, "no name set")
        settings.name = "Aaron"
        #expect(settings.speakerName(linked: true) == "Aaron")
        #expect(settings.speakerName(linked: false) == nil)
    }
}

@Suite struct RetryTests {
    struct Failure: Error {}

    @Test func aSuccessRunsOnce() async throws {
        var calls = 0, prepared = 0
        let value = try await Retry.once(after: .zero, prepare: { prepared += 1 }) {
            calls += 1
            return 7
        }
        #expect(value == 7 && calls == 1 && prepared == 0)
    }

    @Test func aFailureIsRetriedOnceAfterPreparing() async throws {
        var calls = 0, prepared = 0
        let value = try await Retry.once(after: .zero, prepare: { prepared += 1 }) {
            calls += 1
            if calls == 1 { throw Failure() }
            return 7
        }
        #expect(value == 7 && calls == 2 && prepared == 1)
    }

    @Test func aSecondFailureIsThrown() async {
        var calls = 0
        await #expect(throws: Failure.self) {
            try await Retry.once(after: .zero) {
                calls += 1
                throw Failure()
            }
        }
        #expect(calls == 2)
    }
}
