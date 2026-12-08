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

    /// What listening reports: finished messages, and the sentence still being spoken.
    func connectListening() {
        listener.onUtterance = { [weak self] heard in
            self?.heard(heard)
            if let number = heard.number { self?.drafts.finish(number) }
        }
        listener.onDraft = { [weak self] number, reading in self?.drafts.update(number, reading) }
        listener.onHearingChanged = { [weak self] hearing in self?.narrator.isHearing = hearing }
        drafts.targets = { [weak self] in self?.activeLanguages ?? [] }
    }

    /// Switching restarts listening when it's on (see `ListeningController.preferredEngine`).
    func setSpeechEngine(_ engine: SpeechEngine) {
        settingsStore.update { $0.speechEngine = engine }
        listener.preferredEngine = engine
    }
}
