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
