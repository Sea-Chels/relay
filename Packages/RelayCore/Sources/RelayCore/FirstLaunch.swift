/// Whether to show the two-screen welcome. It shows once, on a fresh install: someone upgrading from a
/// version without it already has preferences and goes straight to the conversation.
public enum FirstLaunch {
    /// `finished`: the stored answer, nil before one was ever stored.
    public static func needsWelcome(finished: Bool?, hasEarlierPreferences: Bool) -> Bool {
        !(finished ?? hasEarlierPreferences)
    }

    /// Whether to delete leftover Keychain items (PIN, erase code, conversation key): iOS keeps them after
    /// the app is deleted, so a reinstall would otherwise still ask for the old PIN. `cleared`: the stored
    /// answer, false while a failed clear still needs retrying, nil before one was ever stored. With no
    /// answer, only a fresh install (no app data at all) clears; an upgrade keeps its PIN.
    public static func clearsLeftoverSecrets(cleared: Bool?, hasAppData: Bool) -> Bool {
        cleared.map { !$0 } ?? !hasAppData
    }
}
