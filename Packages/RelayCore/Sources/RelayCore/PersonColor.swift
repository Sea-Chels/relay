/// The color someone picks for themselves in Settings. In a shared conversation it travels with their
/// introduction and their messages, so their name shows in it on every phone.
public enum PersonColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case blue, teal, green, violet, rose, orange

    public var id: Self { self }

    public var label: String {
        rawValue.capitalized
    }

    /// Fitted so names in it meet `ColorTheme.textContrast` on every theme's surfaces (`PersonColorTests`):
    /// one shade for the regular themes, a stronger one for high contrast.
    public func shade(in theme: ColorTheme) -> Shade {
        let (light, dark, strongLight, strongDark): (UInt32, UInt32, UInt32, UInt32) = switch self {
        case .blue: (0x2157CE, 0x628BE6, 0x153782, 0x83A4EB)
        case .teal: (0x0D6A6E, 0x14A3A8, 0x084346, 0x16B6BC)
        case .green: (0x2A6D33, 0x3FA34D, 0x1A4320, 0x4DBA5C)
        case .violet: (0x713AD9, 0x9F79E6, 0x461C95, 0xB496EB)
        case .rose: (0xB31E52, 0xE45C8B, 0x711334, 0xEB86A9)
        case .orange: (0x914F14, 0xE07A1F, 0x5B320D, 0xE59146)
        }
        return theme == .highContrast ? Shade(light: strongLight, dark: strongDark) : Shade(light: light, dark: dark)
    }
}
