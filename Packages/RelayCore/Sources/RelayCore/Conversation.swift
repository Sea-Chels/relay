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
    /// Which voice said it, numbered within the conversation (see `SpeakerAttribution`); nil when unknown.
    public internal(set) var speaker: Int?
    public internal(set) var translations: [LanguageID: TranslationResult]

    public init(
        id: UUID = UUID(), seat: Seat, sourceLanguage: LanguageID, sourceText: String,
        spokenAt: Date, speaker: Int? = nil, translations: [LanguageID: TranslationResult] = [:]
    ) {
        self.id = id
        self.seat = seat
        self.sourceLanguage = sourceLanguage
        self.sourceText = sourceText
        self.spokenAt = spokenAt
        self.speaker = speaker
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

    /// The first voice number a resumed conversation may hand out; its old messages' audio is gone, so
    /// their numbers can't be matched again.
    public var nextSpeaker: Int {
        (utterances.compactMap(\.speaker).max() ?? 0) + 1
    }

    /// A voice heard in fewer messages than this gets no tag and doesn't count as another person: one-off
    /// "voices" are usually one person sounding different (on device: a whisper), a cough or a mislabel.
    public static let messagesBeforeTagging = 2

    /// The number shown on each message's speaker tag. Voices are numbered 1, 2, … per language in order
    /// of first appearance, counting only voices heard in at least `messagesBeforeTagging` messages, and
    /// only in a language where more than one such voice was heard, so a one-on-one conversation shows
    /// no tags.
    public var speakerTags: [UUID: Int] {
        var messages: [LanguageID: [Int: Int]] = [:]
        for utterance in utterances {
            guard let speaker = utterance.speaker else { continue }
            messages[utterance.sourceLanguage, default: [:]][speaker, default: 0] += 1
        }
        var order: [LanguageID: [Int]] = [:]
        for utterance in utterances {
            guard let speaker = utterance.speaker,
                  messages[utterance.sourceLanguage]?[speaker] ?? 0 >= Self.messagesBeforeTagging,
                  !order[utterance.sourceLanguage, default: []].contains(speaker)
            else { continue }
            order[utterance.sourceLanguage, default: []].append(speaker)
        }
        var tags: [UUID: Int] = [:]
        for utterance in utterances {
            guard let speaker = utterance.speaker,
                  let voices = order[utterance.sourceLanguage], voices.count > 1,
                  let position = voices.firstIndex(of: speaker)
            else { continue }
            tags[utterance.id] = position + 1
        }
        return tags
    }

    /// Applies speaker numbers by message; messages no longer in the conversation are ignored.
    public mutating func setSpeakers(_ speakers: [UUID: Int]) {
        for index in utterances.indices {
            if let speaker = speakers[utterances[index].id] { utterances[index].speaker = speaker }
        }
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
        let tags = speakerTags
        return utterances.map { utterance in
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
                speakerTag: tags[utterance.id]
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
    /// See `Conversation.speakerTags`.
    public let speakerTag: Int?
}
