import RelayCore
import SwiftUI

/// Every shared visual value lives here; views reference these instead of re-typing literals.
enum Theme {
    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
    }

    enum Radius {
        static let bubble: CGFloat = 16
        static let control: CGFloat = 14
    }

    enum Size {
        static let talkButtonHeight: CGFloat = 72
        static let minTouchTarget: CGFloat = 44
        static let toolbarIcon: CGFloat = 20
    }

    enum Motion {
        static let listeningPulse: Animation = .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
        static let pulseScale: CGFloat = 1.04
    }

    enum Opacity {
        static let ownBubble = 0.18
        static let secondaryText = 0.7
        static let blockedControl = 0.35
    }

    static func accent(_ seat: Seat) -> Color {
        switch seat {
        case .near: .blue
        case .far: .orange
        }
    }

    static let otherBubble = Color(.secondarySystemBackground)
    static let screenBackground = Color(.systemBackground)
    static let divider = Color(.separator)
}

extension View {
    /// Chat bubble recipe: own messages tinted with the seat accent, the other person's neutral.
    func bubble(isOwn: Bool, accent: Color) -> some View {
        padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(
                isOwn ? accent.opacity(Theme.Opacity.ownBubble) : Theme.otherBubble,
                in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous)
            )
    }
}
