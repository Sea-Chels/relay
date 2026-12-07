import Foundation

/// One touch on the mic orb: a quick tap toggles open mic; a press held past `holdDelay` talks until
/// it's let go; a sideways swipe switches the mic.
public struct MicPress: Sendable {
    public enum Action: Equatable, Sendable {
        case toggle, startHold, endHold, switchMic
    }

    /// Long enough that a tap never becomes a hold; short enough that talking can start right away.
    public static let holdDelay: Duration = .milliseconds(300)
    /// Points sideways, more than up or down, that make a press a swipe; a tap wobbles far less.
    public static let swipeDistance = 40.0

    private var isDown = false
    private var isHolding = false
    private var isSwiping = false

    public init() {}

    /// False for a touch already in progress (gestures report every movement).
    public mutating func pressed() -> Bool {
        guard !isDown else { return false }
        (isDown, isHolding, isSwiping) = (true, false, false)
        return true
    }

    /// The touch moved this far from where it began. A swipe has to start before a hold does.
    public mutating func moved(dx: Double, dy: Double) {
        guard isDown, !isHolding, abs(dx) >= Self.swipeDistance, abs(dx) > abs(dy) else { return }
        isSwiping = true
    }

    /// The press lasted `holdDelay`.
    public mutating func heldLongEnough() -> Action? {
        guard isDown, !isHolding, !isSwiping else { return nil }
        isHolding = true
        return .startHold
    }

    public mutating func released() -> Action? {
        guard isDown else { return nil }
        defer { (isDown, isHolding, isSwiping) = (false, false, false) }
        if isHolding { return .endHold }
        return isSwiping ? .switchMic : .toggle
    }
}
