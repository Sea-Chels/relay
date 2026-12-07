import Foundation
import Testing
@testable import RelayCore

struct PersonColorTests {
    @Test(arguments: ColorTheme.allCases, [false, true])
    func namesMeetTheThemesContrast(theme: ColorTheme, dark: Bool) {
        let colors = theme.colors
        let canvas = colors.canvas.value(dark: dark), card = colors.card.value(dark: dark)
        for person in PersonColor.allCases {
            let shade = person.shade(in: theme).value(dark: dark)
            // A name sits on a card, on the canvas, or on its speaker's own tinted bubble.
            for (surface, behind) in [("canvas", canvas), ("card", card),
                                      ("own bubble", shade.over(canvas, opacity: ThemeColors.tint))] {
                #expect(shade.contrast(with: behind) >= theme.textContrast, "\(person) on \(surface)")
            }
            // Settings marks the chosen color with a check.
            #expect(colors.onAccent.value(dark: dark).contrast(with: shade) >= ColorTheme.markContrast, "check on \(person)")
        }
    }

    @Test func highContrastUsesStrongerShades() {
        for person in PersonColor.allCases {
            #expect(person.shade(in: .highContrast) != person.shade(in: .dusk))
            #expect(person.shade(in: .harbor) == person.shade(in: .dusk))
        }
    }

    @Test func colorTravelsOnlyWithAName() {
        var settings = AppSettings()
        settings.personColor = .teal
        #expect(settings.speakerColor(linked: true) == nil)
        settings.name = "Mina"
        #expect(settings.speakerColor(linked: true) == .teal)
        #expect(settings.speakerColor(linked: false) == nil)
    }

    @Test func settingsKeepTheColor() throws {
        var settings = AppSettings()
        #expect(settings.personColor == nil)
        settings.personColor = .rose
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).personColor == .rose)
    }

    @Test func introductionsFromOlderBuildsHaveNoColor() throws {
        let old = Data(#"{"version":3,"message":{"hello":{"_0":{"phone":"p1","name":"A","language":"en"}}}}"#.utf8)
        let decoded = try #require(PeerMessage.decode(old))
        guard case .hello(let person) = decoded else {
            Issue.record("not an introduction")
            return
        }
        #expect(person.name == "A" && person.color == nil)
    }

    @Test func hostKeepsTheColorWhenStampingTheSender() {
        let claimed = Participant(phone: "claimed", name: "Mina", language: .korean, color: .violet)
        #expect(PeerRouting.accept(.hello(claimed), from: "guest", as: .host)
            == .hello(Participant(phone: "guest", name: "Mina", language: .korean, color: .violet)))
        var list = GuestList()
        #expect(list.asked(.hello(claimed), from: "guest")?.color == .violet)
    }

    @Test func messagesKeepTheirSpeakersColor() {
        let shared = SharedUtterance(
            id: UUID(), phone: "p2", speakerName: "Mina", speakerColor: .orange, language: .korean, text: "안녕",
            start: .now, end: .now, level: -20
        )
        #expect(shared.onLocalClock(receivedAt: .now.addingTimeInterval(60), allowedDelay: 10).speakerColor == .orange)
        #expect(shared.from("p3").speakerColor == .orange)
        #expect(Utterance(shared, myPhone: "p1").speakerColor == .orange)
    }
}
