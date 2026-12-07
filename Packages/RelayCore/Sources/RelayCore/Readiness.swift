/// Something that must be on the device before Relay works in airplane mode.
public enum Requirement: Hashable, Sendable {
    case microphone
    case speech(LanguageID)
    case translation(from: LanguageID, to: LanguageID)

    /// Requirements for a set of languages: mic, each language's speech model,
    /// and every ordered pair of distinct languages for translation.
    public static func all(for languages: [LanguageID]) -> [Requirement] {
        var unique: [LanguageID] = []
        for language in languages where !unique.contains(language) {
            unique.append(language)
        }
        let pairs = unique.flatMap { source in
            unique.filter { $0 != source }.map { Requirement.translation(from: source, to: $0) }
        }
        return [.microphone] + unique.map(Requirement.speech) + pairs
    }
}

public enum RequirementStatus: Sendable, Equatable {
    case checking
    case ready
    /// User can fix it now: grant permission or download (needs a connection once).
    case needsAction
    case working
    /// Can't be fixed in-app: unsupported language/device, or permission denied in Settings.
    case unavailable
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
        requirements.allSatisfy { status(of: $0) == .ready }
    }

    public var isChecking: Bool {
        requirements.contains { status(of: $0) == .checking }
    }
}
