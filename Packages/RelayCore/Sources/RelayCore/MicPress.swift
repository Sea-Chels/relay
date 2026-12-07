import Foundation

/// One touch on the mic orb: a quick tap toggles open mic; a press held past `holdDelay` talks until
/// it's let go.
public struct MicPress: Sendable {
    public enum Action: Equatable, Sendable {
        case toggle, startHold, endHold
    }

    /// Long enough that a tap never becomes a hold; short enough that talking can start right away.
    public static let holdDelay: Duration = .milliseconds(300)

    private var isDown = false
    private var isHolding = false

    public init() {}

    /// False for a touch already in progress (gestures report every movement).
    public mutating func pressed() -> Bool {
        guard !isDown else { return false }
        (isDown, isHolding) = (true, false)
        return true
    }

    /// The press lasted `holdDelay`.
    public mutating func heldLongEnough() -> Action? {
        guard isDown, !isHolding else { return nil }
        isHolding = true
        return .startHold
    }

    public mutating func released() -> Action? {
        guard isDown else { return nil }
        defer { (isDown, isHolding) = (false, false) }
        return isHolding ? .endHold : .toggle
    }
}
