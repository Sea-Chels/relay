import Foundation

/// A color as 0xRRGGBB, in sRGB.
public struct RGB: Hashable, Sendable {
    public let hex: UInt32

    public init(_ hex: UInt32) {
        self.hex = hex
    }

    /// Red, green and blue, each 0...1.
    public var channels: (red: Double, green: Double, blue: Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    /// WCAG 2's relative luminance.
    public var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let (red, green, blue) = channels
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2's contrast ratio, 1...21.
    public func contrast(with other: RGB) -> Double {
        let (darker, lighter) = luminance < other.luminance ? (luminance, other.luminance) : (other.luminance, luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// This color laid over `background` at `opacity`, as the eye sees it.
    public func over(_ background: RGB, opacity: Double) -> RGB {
        func mix(_ shift: UInt32) -> UInt32 {
            let top = Double((hex >> shift) & 0xFF), bottom = Double((background.hex >> shift) & 0xFF)
            return UInt32((top * opacity + bottom * (1 - opacity)).rounded()) << shift
        }
        return RGB(mix(16) | mix(8) | mix(0))
    }
}

/// One role's color in light and dark mode.
public struct Shade: Hashable, Sendable {
    public let light: RGB
    public let dark: RGB

    public init(light: UInt32, dark: UInt32) {
        self.light = RGB(light)
        self.dark = RGB(dark)
    }

    public func value(dark isDark: Bool) -> RGB {
        isDark ? dark : light
    }
}

/// Every color Relay draws with, named by role.
public struct ThemeColors: Hashable, Sendable {
    /// The phone's owner (the near seat).
    public let primary: Shade
    /// The person across the table (the far seat).
    public let partner: Shade
    /// Text and symbols on a filled `primary` or `partner`.
    public let onAccent: Shade
    public let canvas: Shade
    public let card: Shade
    public let ink: Shade
    public let muted: Shade
    public let success: Shade
    public let warning: Shade
    public let danger: Shade

    /// How strongly a color washes a surface: own messages, warning chips.
    public static let tint = 0.16
}

/// The look chosen in Settings. Every theme's text meets WCAG AA (4.5:1) on every surface it sits on;
/// high contrast meets AAA (7:1). `ColorThemeTests` checks each pair.
public enum ColorTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case dusk, harbor, meadow, highContrast

    public static let standard = ColorTheme.dusk

    public var id: Self { self }

    public var label: String {
        switch self {
        case .dusk: "Dusk"
        case .harbor: "Harbor"
        case .meadow: "Meadow"
        case .highContrast: "High contrast"
        }
    }

    /// The contrast every text color keeps against what's behind it.
    public var textContrast: Double {
        self == .highContrast ? 7 : 4.5
    }

    /// WCAG's minimum for symbols and other non-text marks.
    public static let markContrast = 3.0

    public var colors: ThemeColors {
        switch self {
        case .dusk:
            ThemeColors(
                primary: Shade(light: 0x434FD3, dark: 0x8E97FF), partner: Shade(light: 0xAB351E, dark: 0xFF8E78),
                onAccent: Shade(light: 0xFFFFFF, dark: 0x111214),
                canvas: Shade(light: 0xF6F3EE, dark: 0x111214), card: Shade(light: 0xFFFFFF, dark: 0x1C1D21),
                ink: Shade(light: 0x1D1C1A, dark: 0xF2F0EC), muted: Shade(light: 0x6F6C65, dark: 0xA09EA5),
                success: Shade(light: 0x2E9E6A, dark: 0x5BD69B), warning: Shade(light: 0xC57D19, dark: 0xF4B550),
                danger: Shade(light: 0xC03D36, dark: 0xFF7A70)
            )
        case .harbor:
            ThemeColors(
                primary: Shade(light: 0x0C6972, dark: 0x4FC8D2), partner: Shade(light: 0xA7355B, dark: 0xFF8FB0),
                onAccent: Shade(light: 0xFFFFFF, dark: 0x0E1418),
                canvas: Shade(light: 0xF1F4F6, dark: 0x0E1418), card: Shade(light: 0xFFFFFF, dark: 0x18212A),
                ink: Shade(light: 0x16202A, dark: 0xEDF2F5), muted: Shade(light: 0x616D78, dark: 0x96A4AF),
                success: Shade(light: 0x2E9E6A, dark: 0x5BD69B), warning: Shade(light: 0xC57D19, dark: 0xF4B550),
                danger: Shade(light: 0xC03D36, dark: 0xFF7A70)
            )
        case .meadow:
            ThemeColors(
                primary: Shade(light: 0x366D33, dark: 0x8BD07F), partner: Shade(light: 0x7F45AB, dark: 0xC9A2F0),
                onAccent: Shade(light: 0xFFFFFF, dark: 0x101410),
                canvas: Shade(light: 0xF3F5EE, dark: 0x101410), card: Shade(light: 0xFFFFFF, dark: 0x1A201A),
                ink: Shade(light: 0x1B2117, dark: 0xEEF2EA), muted: Shade(light: 0x666D60, dark: 0x9BA494),
                success: Shade(light: 0x2E9E6A, dark: 0x5BD69B), warning: Shade(light: 0xC57D19, dark: 0xF4B550),
                danger: Shade(light: 0xC03D36, dark: 0xFF7A70)
            )
        case .highContrast:
            ThemeColors(
                primary: Shade(light: 0x1B29A2, dark: 0xB3BAFF), partner: Shade(light: 0x71190A, dark: 0xFFB3A3),
                onAccent: Shade(light: 0xFFFFFF, dark: 0x000000),
                canvas: Shade(light: 0xEBEBEB, dark: 0x000000), card: Shade(light: 0xFFFFFF, dark: 0x1A1A1A),
                ink: Shade(light: 0x000000, dark: 0xFFFFFF), muted: Shade(light: 0x3A3A3A, dark: 0xD0D0D0),
                success: Shade(light: 0x1B7A4C, dark: 0x7CE8B0), warning: Shade(light: 0x9A5B00, dark: 0xFFC66B),
                danger: Shade(light: 0x911E18, dark: 0xFFA8A1)
            )
        }
    }
}
