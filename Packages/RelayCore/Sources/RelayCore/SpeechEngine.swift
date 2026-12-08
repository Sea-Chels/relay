/// Which model turns speech into text. Apple's recognizers stream while someone talks; Cohere Transcribe
/// 2 Nano is about twice as accurate in English on the benchmark but runs once each sentence has ended
/// (see docs/cohere-prototype.md). Higher accuracy is opt-in.
public enum SpeechEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, higherAccuracy

    public var id: Self { self }

    public var label: String {
        switch self {
        case .standard: "Standard"
        case .higherAccuracy: "Higher accuracy"
        }
    }

    /// The engine that actually listens: higher accuracy needs the model on this phone and every seated
    /// language among the ones it knows; otherwise Apple's recognizers stand in.
    public func effective(languages: [LanguageID], modelAvailable: Bool) -> SpeechEngine {
        guard self == .higherAccuracy, modelAvailable, languages.allSatisfy({ $0.cohereCode != nil }) else {
            return .standard
        }
        return .higherAccuracy
    }
}

extension LanguageID {
    /// Cohere Transcribe's language token, without the `<|…|>`; nil for a language it doesn't know.
    public var cohereCode: String? {
        switch self {
        case .english: "en"
        case .korean: "ko"
        case .spanish: "es"
        case .mandarin: "zh"
        case .cantonese: nil
        }
    }
}

/// How one Cohere pass over a sentence fits Relay's choice of language.
public enum CohereReading {
    /// The language to tell the model, nil to let it pick. Told the wrong language, it still writes what
    /// was said; the hint matters on short clips ("네" came out as "Big." without it). So it gets the
    /// only seated language, or Whisper's leading one when Whisper voted.
    public static func prompt(vote: [LanguageID: Double]?, seated: [LanguageID]) -> LanguageID? {
        if seated.count == 1 { return seated.first }
        return vote.flatMap(SpokenLanguage.leader(of:))?.language
    }

    /// Which seated language the text is in: the one whose script it's written in; between languages
    /// sharing a script, the one the model was told, else the first seated.
    public static func language(of text: String, prompted: LanguageID?, seated: [LanguageID]) -> LanguageID? {
        guard let best = seated.map({ $0.info.script.share(in: text) }).max(), best > 0 else { return prompted ?? seated.first }
        let matching = seated.filter { $0.info.script.share(in: text) == best }
        if let prompted, matching.contains(prompted) { return prompted }
        return matching.first
    }
}
