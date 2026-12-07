import RelayCore

/// How this phone listens and reads aloud, which depends on whether it's linked to other phones.
extension AppModel {
    /// Linked to other phones, each phone listens only for its owner, in their language, and translates
    /// only into it; alone, it does both seats.
    var activeLanguages: [LanguageID] {
        let languages = link.isLinked ? [seatLanguages.near] : seatLanguages.all
        return languages.removingDuplicates()
    }

    var readAloudSeats: Set<Seat> {
        ReadAloud.seats(settings.readAloud, linked: link.isLinked)
    }

    var micSetup: MicSetup {
        MicSetup.choose(readAloud: settings.readAloud, linked: link.isLinked)
    }
}
