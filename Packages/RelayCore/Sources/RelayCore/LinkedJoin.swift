/// What to do with a join code from a link opened outside the app (the Camera app scanning a host's QR).
/// It waits for the sharing screen, and for a name if this phone has none yet. A phone already in a
/// shared conversation is never pulled out of it by a link.
public enum LinkedJoin: Equatable, Sendable {
    case wait
    case join(String)
    case refuse

    public static func decide(code: String?, hasName: Bool, alone: Bool) -> LinkedJoin {
        guard let code else { return .wait }
        guard alone else { return .refuse }
        return hasName ? .join(code) : .wait
    }
}
