import Foundation

/// How long saved conversations are kept after their last message.
public enum Retention: String, CaseIterable, Codable, Sendable, Identifiable {
    case oneDay, sevenDays, fourteenDays, thirtyDays, forever

    public static let standard = Retention.fourteenDays

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .oneDay: "1 day"
        case .sevenDays: "7 days"
        case .fourteenDays: "14 days"
        case .thirtyDays: "30 days"
        case .forever: "Keep forever"
        }
    }

    /// Nil when conversations are never deleted automatically.
    public var duration: TimeInterval? {
        let day: TimeInterval = 24 * 60 * 60
        return switch self {
        case .oneDay: day
        case .sevenDays: 7 * day
        case .fourteenDays: 14 * day
        case .thirtyDays: 30 * day
        case .forever: nil
        }
    }

    public func isExpired(lastActivity: Date, now: Date) -> Bool {
        guard let duration else { return false }
        return now.timeIntervalSince(lastActivity) >= duration
    }
}

/// How the conversation screen is arranged.
public enum ConversationLayout: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Two halves, the top one upside down for someone across the table.
    case faceToFace
    /// Two halves, both upright, for sitting side by side.
    case sideBySide
    /// One chat, every message showing its original and its translations.
    case singleChat

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .faceToFace: "Face to face"
        case .sideBySide: "Side by side"
        case .singleChat: "One chat"
        }
    }

    public var detail: String {
        switch self {
        case .faceToFace: "Split screen; the top half flips for someone across the table."
        case .sideBySide: "Split screen; both halves read the same way up."
        case .singleChat: "One conversation, each message with its translation."
        }
    }
}

/// User preferences, stored as one value. Missing keys decode to defaults, so adding a setting
/// later never resets the others.
public struct AppSettings: Codable, Sendable, Equatable {
    public var layout = ConversationLayout.faceToFace
    public var retention = Retention.standard
    /// What other phones in a conversation call this phone's owner; empty until set. Always stored cleaned
    /// (see `cleanName`).
    public var name = ""
    /// Seats whose reader hears translations into their language read aloud. Off for both by default.
    public var readAloud: Set<Seat> = []
    /// Names, places and terms to listen for (see `WordList`). Always stored cleaned.
    public var listenFor: [String] = []
    /// How Korean translations address the listener.
    public var koreanLevel = HonorificLevel.standard
    public var colorTheme = ColorTheme.standard
    /// This phone's owner's color in shared conversations; nil until picked.
    public var personColor: PersonColor?
    public var speechEngine = SpeechEngine.standard

    public static let maximumNameLength = 30

    public init() {}

    /// The name to put on a message this phone heard. Names tell phones' owners apart, so only messages
    /// said while linked to another phone carry one.
    public func speakerName(linked: Bool) -> String? {
        linked && !name.isEmpty ? name : nil
    }

    /// The color to put on a message this phone heard; travels with the name, so only when it does.
    public func speakerColor(linked: Bool) -> PersonColor? {
        speakerName(linked: linked) == nil ? nil : personColor
    }

    /// Trims, collapses runs of whitespace (a pasted newline would break a one-line tag) and caps the length.
    public static func cleanName(_ raw: String) -> String {
        let words = raw.split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").prefix(maximumNameLength))
    }

    private enum CodingKeys: String, CodingKey {
        case layout, retention, name, readAloud, listenFor, koreanLevel, colorTheme, personColor, speechEngine
        /// Earlier versions stored a single "same direction" switch.
        case sameDirection
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let layout = try? container.decodeIfPresent(ConversationLayout.self, forKey: .layout) {
            self.layout = layout
        } else if (try? container.decodeIfPresent(Bool.self, forKey: .sameDirection)) == true {
            layout = .sideBySide
        }
        retention = (try? container.decodeIfPresent(Retention.self, forKey: .retention)) ?? Retention.standard
        name = Self.cleanName((try? container.decodeIfPresent(String.self, forKey: .name)) ?? "")
        readAloud = (try? container.decodeIfPresent(Set<Seat>.self, forKey: .readAloud)) ?? []
        koreanLevel = (try? container.decodeIfPresent(HonorificLevel.self, forKey: .koreanLevel)) ?? .standard
        colorTheme = (try? container.decodeIfPresent(ColorTheme.self, forKey: .colorTheme)) ?? .standard
        personColor = try? container.decodeIfPresent(PersonColor.self, forKey: .personColor)
        speechEngine = (try? container.decodeIfPresent(SpeechEngine.self, forKey: .speechEngine)) ?? .standard
        listenFor = WordList.clean(((try? container.decodeIfPresent([String].self, forKey: .listenFor)) ?? []).joined(separator: "\n"))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(layout, forKey: .layout)
        try container.encode(retention, forKey: .retention)
        try container.encode(name, forKey: .name)
        try container.encode(readAloud, forKey: .readAloud)
        try container.encode(listenFor, forKey: .listenFor)
        try container.encode(koreanLevel, forKey: .koreanLevel)
        try container.encode(colorTheme, forKey: .colorTheme)
        try container.encodeIfPresent(personColor, forKey: .personColor)
        try container.encode(speechEngine, forKey: .speechEngine)
    }
}
