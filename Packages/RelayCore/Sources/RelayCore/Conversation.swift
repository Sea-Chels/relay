import Foundation

public enum TranslationEngine: String, Codable, Sendable {
    case apple, gemma, cache
    /// Apple Translation's draft rewritten by Apple's on-device model (see `HonorificLevel`).
    case appleIntelligence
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
    public internal(set) var sourceText: String
    /// When the talking ended; a sentence carried on (see `Continuation`) moves it to its latest part.
    public internal(set) var spokenAt: Date
    /// The name of whoever said it, from their phone's settings; nil when it's unknown or unset.
    public let speakerName: String?
    /// Their color, from their phone's settings, sent with the name; nil when unknown or unset.
    public let speakerColor: PersonColor?
    public internal(set) var translations: [LanguageID: TranslationResult]
    /// The recognizer's mean per-word confidence, 0...1, on the phone that heard it; nil on other phones,
    /// when the recognizer reported none, and once corrected.
    public internal(set) var confidence: Double?

    public var mayBeMisheard: Bool { Misheard.isLikely(confidence: confidence) }

    public init(
        id: UUID = UUID(), seat: Seat, sourceLanguage: LanguageID, sourceText: String,
        spokenAt: Date, speakerName: String? = nil, speakerColor: PersonColor? = nil,
        translations: [LanguageID: TranslationResult] = [:], confidence: Double? = nil
    ) {
        self.id = id
        self.seat = seat
        self.sourceLanguage = sourceLanguage
        self.sourceText = sourceText
        self.spokenAt = spokenAt
        self.speakerName = speakerName
        self.speakerColor = speakerColor
        self.translations = translations
        self.confidence = confidence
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
        utterances.map(\.sourceLanguage).removingDuplicates()
    }

    /// Names are shown only once two or more people have named messages; on a phone used alone, its
    /// owner's name on every message would be noise.
    public var showsSpeakerNames: Bool {
        Set(utterances.compactMap(\.speakerName)).count > 1
    }

    public func contains(_ id: UUID) -> Bool {
        utterances.contains { $0.id == id }
    }

    /// Adds `utterance` in spoken order: messages from other phones can arrive slightly out of order.
    public mutating func append(_ utterance: Utterance) {
        let index = utterances.lastIndex { $0.spokenAt <= utterance.spokenAt }.map { $0 + 1 } ?? 0
        utterances.insert(utterance, at: index)
    }

    public mutating func remove(_ ids: Set<UUID>) {
        utterances.removeAll { ids.contains($0.id) }
    }

    /// Returns false when the utterance no longer exists (e.g. the conversation was replaced mid-flight).
    @discardableResult
    public mutating func record(_ result: TranslationResult, for key: TranslationKey) -> Bool {
        guard let index = utterances.firstIndex(where: { $0.id == key.utteranceID }) else { return false }
        utterances[index].translations[key.target] = result
        return true
    }

    /// Replaces a message's text and drops its translations, so they're made again from the new text.
    /// Returns the cleaned text, or nil when there's no such message or nothing changed.
    @discardableResult
    public mutating func correct(_ id: UUID, to text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let index = utterances.firstIndex(where: { $0.id == id }),
              utterances[index].sourceText != cleaned
        else { return nil }
        utterances[index].sourceText = cleaned
        utterances[index].translations = [:]
        utterances[index].confidence = nil
        return cleaned
    }

    /// Adds the rest of a sentence to its message and drops the translations, so the whole sentence is
    /// translated together. Returns the joined text, or nil when there's no such message.
    @discardableResult
    public mutating func extend(_ id: UUID, with rest: String, confidence: Double?, endedAt end: Date) -> String? {
        guard let index = utterances.firstIndex(where: { $0.id == id }) else { return nil }
        let first = utterances[index]
        let joined = Continuation.join(first.sourceText, rest, language: first.sourceLanguage)
        utterances[index].sourceText = joined
        utterances[index].spokenAt = end
        utterances[index].translations = [:]
        utterances[index].confidence = Continuation.confidence(
            first.confidence, first.sourceText.count, confidence, rest.count
        )
        return joined
    }

    /// False once the job's message is gone or was corrected after the job started: its result is stale.
    public func isCurrent(_ job: TranslationJob) -> Bool {
        utterances.contains { $0.id == job.key.utteranceID && $0.sourceText == job.text }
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
        let names = showsSpeakerNames
        return utterances.map { Self.line(for: $0, reader: reader, failed: failed, showsName: names) }
    }

    /// One message as one reader sees it; nil when it isn't in the conversation.
    public func line(for id: UUID, reader: LanguageID, failed: Set<TranslationKey>) -> TranscriptLine? {
        utterances.first { $0.id == id }
            .map { Self.line(for: $0, reader: reader, failed: failed, showsName: showsSpeakerNames) }
    }

    private static func line(
        for utterance: Utterance, reader: LanguageID, failed: Set<TranslationKey>, showsName: Bool
    ) -> TranscriptLine {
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
            sourceText: kind == .original ? nil : utterance.sourceText, kind: kind,
            speakerName: showsName ? utterance.speakerName : nil, speakerColor: showsName ? utterance.speakerColor : nil,
            mayBeMisheard: utterance.mayBeMisheard
        )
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
    /// Set only when the conversation shows names (see `Conversation.showsSpeakerNames`).
    public let speakerName: String?
    /// Set with `speakerName`, when the speaker picked one.
    public let speakerColor: PersonColor?
    /// The original may be misheard (see `Misheard`), so this line, translated or not, may be wrong.
    public let mayBeMisheard: Bool
}
