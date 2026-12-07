import Foundation

public enum TranslationEngine: String, Codable, Sendable {
    case apple, gemma, cache
}

public enum TranslationQuality: String, Codable, Sendable {
    case draft, refined
}

public struct TranslationResult: Codable, Sendable, Equatable {
    public var text: String
    public var engine: TranslationEngine
    public var quality: TranslationQuality

    public init(text: String, engine: TranslationEngine, quality: TranslationQuality) {
        self.text = text
        self.engine = engine
        self.quality = quality
    }
}

public struct Utterance: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let seat: Seat
    public let sourceLanguage: LanguageID
    public let sourceText: String
    public let spokenAt: Date
    public internal(set) var translations: [LanguageID: TranslationResult]

    public init(
        id: UUID = UUID(), seat: Seat, sourceLanguage: LanguageID, sourceText: String,
        spokenAt: Date, translations: [LanguageID: TranslationResult] = [:]
    ) {
        self.id = id
        self.seat = seat
        self.sourceLanguage = sourceLanguage
        self.sourceText = sourceText
        self.spokenAt = spokenAt
        self.translations = translations
    }
}

public struct TranslationKey: Hashable, Sendable {
    public let utteranceID: UUID
    public let target: LanguageID

    public init(utteranceID: UUID, target: LanguageID) {
        self.utteranceID = utteranceID
        self.target = target
    }
}

public struct TranslationJob: Hashable, Sendable {
    public let key: TranslationKey
    public let text: String
    public let source: LanguageID
    public var target: LanguageID { key.target }
}

public struct Conversation: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    public private(set) var utterances: [Utterance]

    public init(id: UUID = UUID(), createdAt: Date, utterances: [Utterance] = []) {
        self.id = id
        self.createdAt = createdAt
        self.utterances = utterances
    }

    /// When anything last happened: retention counts from here.
    public var lastActivity: Date {
        utterances.last?.spokenAt ?? createdAt
    }

    /// Every language heard, in order of first appearance.
    public var spokenLanguages: [LanguageID] {
        utterances.reduce(into: []) { if !$0.contains($1.sourceLanguage) { $0.append($1.sourceLanguage) } }
    }

    public mutating func append(_ utterance: Utterance) {
        utterances.append(utterance)
    }

    /// Returns false when the utterance no longer exists (e.g. the conversation was replaced mid-flight).
    @discardableResult
    public mutating func record(_ result: TranslationResult, for key: TranslationKey) -> Bool {
        guard let index = utterances.firstIndex(where: { $0.id == key.utteranceID }) else { return false }
        utterances[index].translations[key.target] = result
        return true
    }

    /// Every (utterance, target language) pair still lacking a translation, oldest utterance first.
    public func missingTranslations(into targets: Set<LanguageID>) -> [TranslationJob] {
        let orderedTargets = targets.sorted { $0.rawValue < $1.rawValue }
        return utterances.flatMap { utterance in
            orderedTargets
                .filter { $0 != utterance.sourceLanguage && utterance.translations[$0] == nil }
                .map {
                    TranslationJob(
                        key: TranslationKey(utteranceID: utterance.id, target: $0),
                        text: utterance.sourceText, source: utterance.sourceLanguage
                    )
                }
        }
    }

    /// The conversation as one reader sees it: everything in their language when available.
    public func transcript(for reader: LanguageID, failed: Set<TranslationKey>) -> [TranscriptLine] {
        utterances.map { utterance in
            let kind: TranscriptLine.Kind
            let text: String
            if utterance.sourceLanguage == reader {
                (kind, text) = (.original, utterance.sourceText)
            } else if let translation = utterance.translations[reader] {
                (kind, text) = (.translated(translation.quality), translation.text)
            } else if failed.contains(TranslationKey(utteranceID: utterance.id, target: reader)) {
                (kind, text) = (.failed, utterance.sourceText)
            } else {
                (kind, text) = (.pending, utterance.sourceText)
            }
            return TranscriptLine(
                id: utterance.id, seat: utterance.seat, text: text,
                sourceText: kind == .original ? nil : utterance.sourceText, kind: kind
            )
        }
    }
}

public struct TranscriptLine: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case original
        case translated(TranslationQuality)
        /// `text` holds the untranslated source until a translation lands.
        case pending
        case failed
    }

    public let id: UUID
    public let seat: Seat
    public let text: String
    public let sourceText: String?
    public let kind: Kind
}
