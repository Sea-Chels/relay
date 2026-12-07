/// A request to start listening made from outside the app (Siri, Shortcuts, the Action button). It waits
/// until Relay has launched, is on screen (iOS won't start the mic from the background) and is unlocked,
/// then starts the mic only if setup is done and it's off.
/// The user touching the mic in the meantime cancels it: their choice is the latest.
public struct StartRequest: Equatable, Sendable {
    public private(set) var isPending = false

    public init() {}

    public mutating func request() {
        isPending = true
    }

    public mutating func cancel() {
        isPending = false
    }

    /// True when the mic should start now. A request that can't be met yet stays pending; one that no
    /// longer applies is dropped.
    /// `onScreen`: launched and frontmost.
    public mutating func settle(onScreen: Bool, locked: Bool, ready: Bool, listening: Bool) -> Bool {
        guard isPending, onScreen, !locked else { return false }
        isPending = false
        return ready && !listening
    }
}
