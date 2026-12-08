import RelayCore
import SwiftUI
import UIKit

/// Every shared visual value lives here; views reference these instead of re-typing literals.
enum Theme {
    enum Spacing {
        /// Between a title and its one-line detail.
        static let xxs = xs / 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let bubble: CGFloat = 22
        static let card: CGFloat = 20
        static let chip: CGFloat = 999
        /// Inputs and framed content inside a card: the card's radius less its padding, so the curves nest.
        static let field: CGFloat = card - Spacing.l + Spacing.s
    }

    enum Size {
        static let minTouchTarget: CGFloat = 44
        static let micOrb: CGFloat = 64
        static let micGlow: CGFloat = 96
        static let toolbarIcon: CGFloat = 18
        static let progressRing: CGFloat = 26
        static let ringLine: CGFloat = 3
        static let hearingDot: CGFloat = 6
        /// A color theme's preview in Settings.
        static let swatch: CGFloat = minTouchTarget
        static let joinCode: CGFloat = 200
        static let scanner: CGFloat = 260
        static let pinField: CGFloat = 220
        /// The "Show them" card's text before Dynamic Type scaling: readable at arm's length.
        static let showThemText: CGFloat = 48
    }

    enum Motion {
        static let breathe: Animation = .easeInOut(duration: 1.4).repeatForever(autoreverses: true)
        static let speaking: Animation = .easeInOut(duration: 0.45).repeatForever(autoreverses: true)
        static let settle: Animation = .spring(response: 0.35, dampingFraction: 0.85)
        /// Words of a sentence still being spoken, easing in as the recognizer revises them.
        static let draft: Animation = .easeOut(duration: 0.25)
        static let glowScale: CGFloat = 1.18
        static let dotBounce: Animation = .easeInOut(duration: 0.5).repeatForever(autoreverses: true)
        static let dotStagger: Double = 0.15
    }

    enum Opacity {
        /// A color laid over a surface as a light wash.
        static let tint = ThemeColors.tint
        static let ownBubble = tint
        static let secondaryText = 0.65
        static let glow = 0.35
        static let disabled = 0.4
        static let hairline = 0.08
    }

    /// The chosen `ColorTheme`'s colors. Each resolves against the view's traits, so a theme or
    /// light/dark change redraws every screen (see `ColorThemeTrait`).
    enum Palette {
        /// Near seat: the phone's owner.
        static let primary = role(\.primary)
        /// Far seat: the person across the table.
        static let partner = role(\.partner)
        /// Text and symbols on a filled `primary` or `partner`.
        static let onAccent = role(\.onAccent)
        static let canvas = role(\.canvas)
        static let card = role(\.card)
        static let ink = role(\.ink)
        static let muted = role(\.muted)
        static let success = role(\.success)
        static let warning = role(\.warning)
        static let danger = role(\.danger)

        /// Someone's chosen color, in the current theme's shade of it.
        static func person(_ color: PersonColor) -> Color {
            Color(UIColor { traits in
                UIColor(color.shade(in: traits[ColorThemeTrait.self]).value(dark: traits.userInterfaceStyle == .dark))
            })
        }
        /// Behind a QR code in every theme: scanners need dark modules on light.
        static let scanLight = Color.white

        private static func role(_ role: any KeyPath<ThemeColors, Shade> & Sendable) -> Color {
            Color(UIColor { traits in
                UIColor(traits[ColorThemeTrait.self].colors[keyPath: role].value(dark: traits.userInterfaceStyle == .dark))
            })
        }
    }

    enum Typography {
        static let transcript = Font.system(.title3, design: .rounded)
        /// `transcript` for UIKit text views.
        static var transcriptUIKit: UIFont {
            let base = UIFont.preferredFont(forTextStyle: .title3)
            return base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 0) } ?? base
        }
        static let chip = Font.system(.subheadline, design: .rounded).weight(.semibold)
        static let caption = Font.system(.caption, design: .rounded)
        static let title = Font.system(.headline, design: .rounded)
        static let status = Font.system(.footnote, design: .rounded).weight(.medium)
        static let code = Font.system(.title2, design: .monospaced).weight(.semibold)
        static let speaker = Font.system(.caption, design: .rounded).weight(.semibold)
        /// A screen's one big heading.
        static let display = Font.system(.largeTitle, design: .rounded).weight(.bold)
        /// The seat's language name, faint, in an empty half.
        static let watermark = display
    }

    /// SF Symbol sizes, by role.
    enum Icon {
        /// The one symbol a screen is about: the lock, setup's status.
        static let hero = Font.largeTitle
        /// The mic orb's symbol.
        static let control = Font.title2.weight(.semibold)
        /// Leads a banner that needs attention.
        static let status = Font.title2
        /// Sits in a row beside text.
        static let inline = Font.title3
        /// The round buttons beside the mic orb.
        static let toolbar = Font.system(size: Size.toolbarIcon, weight: .medium)
        /// The chevron on a menu button.
        static let disclosure = Font.caption.weight(.bold)
    }

    /// A message's color: its speaker's own, when they picked one and the message shows their name;
    /// otherwise their seat's.
    static func accent(_ seat: Seat, person: PersonColor? = nil) -> Color {
        if let person { return Palette.person(person) }
        return switch seat {
        case .near: Palette.primary
        case .far: Palette.partner
        }
    }
}

private extension UIColor {
    convenience init(_ rgb: RGB) {
        let (red, green, blue) = rgb.channels
        self.init(red: red, green: green, blue: blue, alpha: 1)
    }
}

/// The chosen `ColorTheme`, as a UIKit trait so dynamic colors can read it while resolving. Bridged to
/// SwiftUI's `colorTheme` environment value, so a view can preview another theme.
struct ColorThemeTrait: UITraitDefinition {
    static let defaultValue = ColorTheme.standard
    static let affectsColorAppearance = true

    /// Set on every window scene, not as a SwiftUI environment value: sheets are presented by UIKit and
    /// take their traits from the scene, so an environment value set at the root never reached them.
    @MainActor static func apply(_ theme: ColorTheme) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.traitOverrides[ColorThemeTrait.self] = theme
        }
    }
}

private struct ColorThemeKey: EnvironmentKey, UITraitBridgedEnvironmentKey {
    static let defaultValue = ColorTheme.standard

    static func read(from traitCollection: UITraitCollection) -> ColorTheme {
        traitCollection[ColorThemeTrait.self]
    }

    static func write(to mutableTraits: inout any UIMutableTraits, value: ColorTheme) {
        mutableTraits[ColorThemeTrait.self] = value
    }
}

extension EnvironmentValues {
    var colorTheme: ColorTheme {
        get { self[ColorThemeKey.self] }
        set { self[ColorThemeKey.self] = newValue }
    }
}

extension View {
    /// Chat bubble recipe: own messages tinted with the speaker's accent, the other person's on a plain card.
    func bubble(isOwn: Bool, accent: Color) -> some View {
        padding(.horizontal, Theme.Spacing.l)
            .padding(.vertical, Theme.Spacing.m)
            .background(
                isOwn ? AnyShapeStyle(accent.opacity(Theme.Opacity.ownBubble)) : AnyShapeStyle(Theme.Palette.card),
                in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
            )
    }

    /// At least as tall as a finger needs to hit it.
    func touchTarget() -> some View {
        frame(minHeight: Theme.Size.minTouchTarget)
    }

    /// Pill recipe for a warning that sits inside a message: a light warning wash on a card, so it reads
    /// the same on either seat's bubble.
    func warningChip() -> some View {
        padding(.leading, Theme.Spacing.m)
            .padding(.trailing, Theme.Spacing.xs)
            .padding(.vertical, Theme.Spacing.xs)
            .background(Theme.Palette.warning.opacity(Theme.Opacity.tint), in: Capsule())
            .background(Theme.Palette.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Palette.warning.opacity(Theme.Opacity.secondaryText)))
    }

    /// Card recipe for grouped content on the canvas.
    func card() -> some View {
        padding(Theme.Spacing.l)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

/// Something that went wrong, said in place.
struct NoticeText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.Palette.danger)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A thin circular progress indicator; spins when progress is unknown.
struct ProgressRing: View {
    let progress: Double?
    let tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(Theme.Opacity.glow), lineWidth: Theme.Size.ringLine)
            if let progress {
                Circle()
                    .trim(from: 0, to: max(0.02, progress))
                    .stroke(tint, style: StrokeStyle(lineWidth: Theme.Size.ringLine, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Theme.Motion.settle, value: progress)
            } else {
                ProgressView().tint(tint)
            }
        }
        .frame(width: Theme.Size.progressRing, height: Theme.Size.progressRing)
        .accessibilityElement()
        .accessibilityLabel("Downloading")
        .accessibilityValue(progress.map { "\(Int($0 * 100)) percent" } ?? "")
    }
}
