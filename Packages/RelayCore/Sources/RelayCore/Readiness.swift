/// Something that must be on the device before Relay works in airplane mode.
public enum Requirement: Hashable, Sendable {
    case microphone
    case speech(LanguageID)
    case translation(from: LanguageID, to: LanguageID)
    /// Whisper's language-ID model: tells languages apart by sound. Optional — without it the
    /// transcripts alone decide — so it never blocks listening.
    case spokenLanguageModel
    /// The diarization model behind speaker tags. Optional: without it messages simply carry no tag.
    case speakerModel

    /// Requirements for a set of languages: mic, each language's speech model, every ordered pair of
    /// distinct languages for translation, the spoken-language model when there's a choice to make, and
    /// the speaker model.
    public static func all(for languages: [LanguageID]) -> [Requirement] {
        var unique: [LanguageID] = []
        for language in languages where !unique.contains(language) {
            unique.append(language)
        }
        let pairs = unique.flatMap { source in
            unique.filter { $0 != source }.map { Requirement.translation(from: source, to: $0) }
        }
        let detector: [Requirement] = unique.count > 1 ? [.spokenLanguageModel] : []
        return [.microphone] + unique.map(Requirement.speech) + pairs + detector + [.speakerModel]
    }

    public func involves(_ language: LanguageID) -> Bool {
        switch self {
        case .microphone, .spokenLanguageModel, .speakerModel: false
        case .speech(let spoken): spoken == language
        case .translation(let source, let target): source == language || target == language
        }
    }

    public var isDownload: Bool { self != .microphone }

    /// Improves Relay but isn't needed to run offline.
    public var isOptional: Bool { self == .spokenLanguageModel || self == .speakerModel }
}

public enum RequirementStatus: Sendable, Equatable {
    case checking
    case ready
    /// User can fix it now: grant permission or download (needs a connection once).
    case needsAction
    /// Downloading or waiting on a system prompt; progress is 0...1 when the system reports it.
    case working(progress: Double?)
    /// Can't be fixed in-app: unsupported language/device, or permission denied in Settings.
    case unavailable

    public var isWorking: Bool {
        if case .working = self { return true }
        return false
    }
}

public struct ReadinessReport: Sendable, Equatable {
    public let requirements: [Requirement]
    public private(set) var statuses: [Requirement: RequirementStatus]

    public init(requirements: [Requirement]) {
        self.requirements = requirements
        self.statuses = [:]
    }

    public func status(of requirement: Requirement) -> RequirementStatus {
        statuses[requirement] ?? .checking
    }

    public mutating func set(_ status: RequirementStatus, for requirement: Requirement) {
        statuses[requirement] = status
    }

    public var isReadyOffline: Bool {
        requirements.allSatisfy { $0.isOptional || status(of: $0) == .ready }
    }

    public var isChecking: Bool {
        requirements.contains { status(of: $0) == .checking }
    }

    /// Downloads involving `language` that aren't on the device yet.
    public func missingDownloads(for language: LanguageID) -> [Requirement] {
        requirements.filter { $0.involves(language) && status(of: $0) != .ready }
    }

    /// Combined progress across `requirements`: ready counts as 1, unknown progress as 0.
    public func progress(of requirements: [Requirement]) -> Double {
        guard !requirements.isEmpty else { return 1 }
        let total = requirements.reduce(0.0) { sum, requirement in
            switch status(of: requirement) {
            case .ready: sum + 1
            case .working(let progress): sum + (progress ?? 0)
            default: sum
            }
        }
        return total / Double(requirements.count)
    }
}
