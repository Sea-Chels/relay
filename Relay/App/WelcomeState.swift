import Observation
import RelayCore

/// Whether the two-screen welcome still needs showing (see `FirstLaunch`).
@MainActor
@Observable
final class WelcomeState {
    private(set) var isNeeded: Bool

    init() {
        let earlier = Preferences.load(SeatLanguages.self, .seatLanguages) != nil
            || Preferences.load(AppSettings.self, .settings) != nil
        isNeeded = FirstLaunch.needsWelcome(finished: Preferences.load(Bool.self, .welcome), hasEarlierPreferences: earlier)
        // Stored now, so languages picked during the welcome don't count as an upgrade if the app quits.
        if isNeeded { Preferences.save(false, .welcome) }
    }

    func finish() {
        isNeeded = false
        Preferences.save(true, .welcome)
    }
}
