import Foundation
import Testing
@testable import RelayCore

@Suite struct RetentionTests {
    private let now = Date(timeIntervalSince1970: 1_000_000_000)

    @Test func expiresOnlyAfterTheChosenPeriod() {
        let thirteenDays = now.addingTimeInterval(-13 * 86_400)
        let fourteenDays = now.addingTimeInterval(-14 * 86_400)
        #expect(!Retention.fourteenDays.isExpired(lastActivity: thirteenDays, now: now))
        #expect(Retention.fourteenDays.isExpired(lastActivity: fourteenDays, now: now))
        #expect(Retention.oneDay.isExpired(lastActivity: thirteenDays, now: now))
    }

    @Test func foreverNeverExpires() {
        #expect(!Retention.forever.isExpired(lastActivity: .distantPast, now: now))
    }

    @Test func periodsGrowInOrder() {
        let durations = Retention.allCases.compactMap(\.duration)
        #expect(durations == durations.sorted())
        #expect(durations.count == Retention.allCases.count - 1)
    }
}

@Suite struct AppSettingsTests {
    @Test func defaultsToFaceToFaceAndFourteenDays() {
        let settings = AppSettings()
        #expect(settings.layout == .faceToFace)
        #expect(settings.retention == .fourteenDays)
        #expect(settings.readAloud.isEmpty)
    }

    @Test func oldSameDirectionSwitchCarriesOver() throws {
        let on = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"sameDirection":true,"retention":"forever"}"#.utf8))
        #expect(on.layout == .sideBySide && on.retention == .forever)
        let off = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"sameDirection":false}"#.utf8))
        #expect(off.layout == .faceToFace)
    }

    @Test func missingOrUnknownKeysFallBackToDefaults() throws {
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"layout":"hologram","retention":"oneYear"}"#.utf8))
        #expect(unknown == AppSettings())
    }

    @Test func roundTrips() throws {
        var settings = AppSettings()
        settings.layout = .singleChat
        settings.retention = .forever
        settings.readAloud = [.near]
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }
}

@Suite struct ConversationHistoryTests {
    @Test func lastActivityIsTheLatestMessageOrCreation() {
        let created = Date(timeIntervalSince1970: 100)
        var conversation = Conversation(createdAt: created)
        #expect(conversation.lastActivity == created)
        conversation.append(Utterance(seat: .near, sourceLanguage: .english, sourceText: "Hi", spokenAt: .init(timeIntervalSince1970: 200)))
        conversation.append(Utterance(seat: .far, sourceLanguage: .korean, sourceText: "안녕", spokenAt: .init(timeIntervalSince1970: 300)))
        conversation.append(Utterance(seat: .near, sourceLanguage: .english, sourceText: "Bye", spokenAt: .init(timeIntervalSince1970: 400)))
        #expect(conversation.lastActivity == Date(timeIntervalSince1970: 400))
        #expect(conversation.spokenLanguages == [.english, .korean])
    }
}
