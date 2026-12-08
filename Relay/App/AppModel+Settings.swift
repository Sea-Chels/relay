import RelayCore

/// Changing settings, and what each change takes effect on.
extension AppModel {
    func setName(_ name: String) {
        let cleaned = AppSettings.cleanName(name)
        guard cleaned != settings.name else { return }
        settingsStore.update { $0.name = cleaned }
        link.send(.hello(me))
    }

    func setPersonColor(_ color: PersonColor) {
        settingsStore.update { $0.personColor = color }
        link.send(.hello(me))
    }

    func setReadAloud(_ on: Bool, for seat: Seat) {
        settingsStore.update { if on { $0.readAloud.insert(seat) } else { $0.readAloud.remove(seat) } }
        listener.update(mic: micSetup)
        if on, let missing = Speaker.missingVoiceNotice(for: seatLanguages[seat]) { notice = missing }
    }

    /// Applies to translations made from now on.
    func setKoreanLevel(_ level: HonorificLevel) {
        settingsStore.update { $0.koreanLevel = level }
        translations.koreanLevel = level
    }

    /// `text`: as typed, one per line or separated by commas.
    func setListenFor(_ text: String) {
        let words = WordList.clean(text)
        guard words != settings.listenFor else { return }
        settingsStore.update { $0.listenFor = words }
        listener.listenFor = words
        if !words.isEmpty { readiness.prepareWordList(for: seatLanguages.all) }
    }

    func setRetention(_ retention: Retention) {
        settingsStore.update { $0.retention = retention }
        Task { await purgeExpired() }
    }
}
