import Foundation

/// Which new translations Relay reads aloud: one into the language of a seat that turned read-aloud
/// on, of something the other side said moments ago. Translations filled in later (a language switched,
/// a shared conversation's history arriving, a retry long after) stay silent.
public enum ReadAloud {
    /// Older than this, a message is history rather than something just said.
    public static let freshness: TimeInterval = 20

    public static func shouldRead(
        into target: LanguageID, spokenBy speaker: Seat, at spokenAt: Date, now: Date,
        seats: SeatLanguages, readAloud: Set<Seat>
    ) -> Bool {
        let listener = speaker.opposite
        return readAloud.contains(listener) && seats[listener] == target
            && now.timeIntervalSince(spokenAt) <= freshness
    }
}
