/// The "Show them" card: a message full screen, in the language of whoever didn't say it, to turn the
/// phone toward them. Off in a shared conversation, where everyone reads their own phone and translations
/// are made only into this phone's language.
public enum ShowThem {
    public static func language(for speaker: Seat, seats: SeatLanguages, linked: Bool) -> LanguageID? {
        linked ? nil : seats[speaker.opposite]
    }
}
