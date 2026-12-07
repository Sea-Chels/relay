import Foundation
import Observation
import RelayCore

/// A join code from a link opened outside the app (the Camera app scanning a host's QR), waiting for the
/// sharing screen. A newer link replaces one still waiting; see `LinkedJoin` for when it may join.
@MainActor
@Observable
final class JoinLinkInbox {
    private(set) var code: String?

    /// False for anything that isn't a Relay join link.
    func open(_ url: URL) -> Bool {
        guard let code = JoinCode.parseLink(url.absoluteString) else { return false }
        self.code = code
        return true
    }

    /// What to do with the waiting code now. Anything but `.wait` uses it up.
    func take(hasName: Bool, alone: Bool) -> LinkedJoin {
        let decision = LinkedJoin.decide(code: code, hasName: hasName, alone: alone)
        if decision != .wait { code = nil }
        return decision
    }

    /// Closing the sharing screen drops a link still waiting, so it can't join later on its own.
    func forget() {
        code = nil
    }
}
