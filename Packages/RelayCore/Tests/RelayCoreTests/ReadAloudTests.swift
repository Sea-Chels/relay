import Foundation
import Testing
import RelayCore

@Suite struct ReadAloudTests {
    private let seats = SeatLanguages(near: .english, far: .korean)
    private let now = Date(timeIntervalSince1970: 1_000)

    private func reads(into target: LanguageID, by speaker: Seat, secondsAgo: TimeInterval = 2,
                       on readAloud: Set<Seat>) -> Bool {
        ReadAloud.shouldRead(into: target, spokenBy: speaker, at: now.addingTimeInterval(-secondsAgo), now: now,
                             seats: seats, readAloud: readAloud)
    }

    @Test func readsTheOtherSidesWordsToTheSeatThatAskedForIt() {
        #expect(reads(into: .english, by: .far, on: [.near]))
        #expect(reads(into: .korean, by: .near, on: [.far]))
        #expect(!reads(into: .english, by: .far, on: [.far]), "the far seat didn't ask")
        #expect(!reads(into: .english, by: .far, on: []), "off by default")
    }

    @Test func neverReadsYourOwnWordsBackOrAnotherLanguage() {
        #expect(!reads(into: .korean, by: .far, on: [.near, .far]), "a seat's own message")
        #expect(!reads(into: .spanish, by: .far, on: [.near]), "not the listener's language")
    }

    @Test func staysQuietForHistory() {
        #expect(reads(into: .english, by: .far, secondsAgo: ReadAloud.freshness, on: [.near]))
        #expect(!reads(into: .english, by: .far, secondsAgo: ReadAloud.freshness + 1, on: [.near]))
    }
}
