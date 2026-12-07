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

/// User preferences, stored as one value. Missing keys decode to defaults, so adding a setting
/// later never resets the others.
public struct AppSettings: Codable, Sendable, Equatable {
    /// Both halves read the same way up, for sitting side by side instead of across a table.
    public var sameDirection = false
    public var retention = Retention.standard

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sameDirection = try container.decodeIfPresent(Bool.self, forKey: .sameDirection) ?? false
        retention = (try? container.decodeIfPresent(Retention.self, forKey: .retention)) ?? Retention.standard
    }
}
