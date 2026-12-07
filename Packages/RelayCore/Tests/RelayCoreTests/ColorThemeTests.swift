import Foundation
import Testing
@testable import RelayCore

struct ContrastTests {
    @Test func blackOnWhiteIsTheMaximum() {
        #expect(abs(RGB(0x000000).contrast(with: RGB(0xFFFFFF)) - 21) < 0.001)
    }

    @Test func greyJustMissesAA() {
        // #777 on white is the textbook near miss: 4.48.
        let ratio = RGB(0x777777).contrast(with: RGB(0xFFFFFF))
        #expect(ratio > 4.47 && ratio < 4.49)
    }

    @Test func contrastIsSymmetric() {
        #expect(RGB(0x4551D3).contrast(with: RGB(0xF6F3EE)) == RGB(0xF6F3EE).contrast(with: RGB(0x4551D3)))
    }

    @Test func blendingMixesChannels() {
        #expect(RGB(0xFFFFFF).over(RGB(0x000000), opacity: 0.5) == RGB(0x808080))
        #expect(RGB(0xFF0000).over(RGB(0x0000FF), opacity: 1) == RGB(0xFF0000))
    }
}

struct ColorThemeTests {
    struct Pair: CustomStringConvertible {
        let theme: ColorTheme
        let dark: Bool
        let role: String
        let foreground: RGB
        let background: String
        let behind: RGB
        let minimum: Double

        var ratio: Double { foreground.contrast(with: behind) }
        var description: String {
            "\(theme.label) \(dark ? "dark" : "light"): \(role) on \(background), \(ratio) < \(minimum)"
        }
    }

    /// Every place a color meets a surface in the app.
    static func pairs(_ theme: ColorTheme, dark: Bool) -> [Pair] {
        let colors = theme.colors
        func at(_ shade: Shade) -> RGB { shade.value(dark: dark) }
        let canvas = at(colors.canvas), card = at(colors.card)
        let warningChip = at(colors.warning).over(card, opacity: ThemeColors.tint)
        var pairs: [Pair] = []
        func check(_ role: String, _ shade: Shade, on surfaces: [(String, RGB)], minimum: Double) {
            for (name, surface) in surfaces {
                pairs.append(Pair(theme: theme, dark: dark, role: role, foreground: at(shade), background: name,
                                  behind: surface, minimum: minimum))
            }
        }
        let surfaces = [("canvas", canvas), ("card", card)]
        check("ink", colors.ink, on: surfaces + [("warning chip", warningChip)], minimum: theme.textContrast)
        check("muted", colors.muted, on: surfaces, minimum: theme.textContrast)
        check("danger", colors.danger, on: surfaces, minimum: theme.textContrast)
        for (role, accent) in [("primary", colors.primary), ("partner", colors.partner)] {
            // Speaker names sit on the speaker's own tinted bubble; on-accent text sits on the accent.
            let ownBubble = at(accent).over(canvas, opacity: ThemeColors.tint)
            check(role, accent, on: surfaces + [("own bubble", ownBubble)], minimum: theme.textContrast)
            check("on-accent", colors.onAccent, on: [(role, at(accent))], minimum: theme.textContrast)
        }
        check("success", colors.success, on: surfaces, minimum: ColorTheme.markContrast)
        check("warning", colors.warning, on: surfaces, minimum: ColorTheme.markContrast)
        return pairs
    }

    @Test(arguments: ColorTheme.allCases, [false, true])
    func everyPairMeetsItsContrast(theme: ColorTheme, dark: Bool) {
        for pair in Self.pairs(theme, dark: dark) {
            #expect(pair.ratio >= pair.minimum, "\(pair)")
        }
    }

    @Test func highContrastAsksForAAA() {
        #expect(ColorTheme.highContrast.textContrast == 7)
        #expect(ColorTheme.dusk.textContrast == 4.5)
    }

    @Test func settingsKeepTheTheme() throws {
        var settings = AppSettings()
        #expect(settings.colorTheme == .dusk)
        settings.colorTheme = .highContrast
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).colorTheme == .highContrast)
    }

    @Test func olderSettingsGetTheStandardTheme() throws {
        let old = Data(#"{"layout":"singleChat"}"#.utf8)
        #expect(try JSONDecoder().decode(AppSettings.self, from: old).colorTheme == .standard)
    }

    @Test func themesLookDifferent() {
        let accents = Set(ColorTheme.allCases.map { $0.colors.primary })
        #expect(accents.count == ColorTheme.allCases.count)
    }
}
