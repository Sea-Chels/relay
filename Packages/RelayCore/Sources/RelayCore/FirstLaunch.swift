/// Whether to show the two-screen welcome. It shows once, on a fresh install: someone upgrading from a
/// version without it already has preferences and goes straight to the conversation.
public enum FirstLaunch {
    /// `finished`: the stored answer, nil before one was ever stored.
    public static func needsWelcome(finished: Bool?, hasEarlierPreferences: Bool) -> Bool {
        !(finished ?? hasEarlierPreferences)
    }
}
