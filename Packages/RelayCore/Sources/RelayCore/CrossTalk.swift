import Foundation

/// Every phone's mic hears everyone, so one sentence can arrive as a message from several phones. The
/// copy from the phone closest to the speaker, the loudest, is the real one. Every phone applies this
/// same rule to the same messages, so they all agree on what to show.
public enum CrossTalk {
    public struct Heard: Sendable, Equatable {
        public init(_ shared: SharedUtterance) {
            self.init(id: shared.id, phone: shared.phone, start: shared.start, end: shared.end, level: shared.level)
        }

        public let id: UUID
        /// Which phone heard it; copies from one phone are never compared.
        public let phone: String
        public let start: Date
        public let end: Date
        public let level: Float

        public init(id: UUID, phone: String, start: Date, end: Date, level: Float) {
            self.id = id
            self.phone = phone
            self.start = start
            self.end = end
            self.level = level
        }
    }

    public struct Settings: Sendable {
        /// Share of the shorter message's time the two must overlap to be the same speech.
        public var overlap = 0.5
        /// How much louder the kept copy must be. Within this, two people were likely talking at once,
        /// each into their own phone, so both stay. Provisional: tune from device logs.
        public var louderBy: Float = 6

        public init() {}
    }

    /// The messages to hide as quieter copies of another phone's message.
    public static func duplicates(in heard: [Heard], settings: Settings = Settings()) -> Set<UUID> {
        let loudestFirst = heard.sorted { ($0.level, $1.id.uuidString) > ($1.level, $0.id.uuidString) }
        var kept: [Heard] = []
        var hidden: Set<UUID> = []
        for message in loudestFirst {
            let copied = kept.contains { original in
                original.phone != message.phone
                    && original.level - message.level >= settings.louderBy
                    && overlapShare(message, original) >= settings.overlap
            }
            if copied { hidden.insert(message.id) } else { kept.append(message) }
        }
        return hidden
    }

    static func overlapShare(_ a: Heard, _ b: Heard) -> Double {
        let overlap = min(a.end, b.end).timeIntervalSince(max(a.start, b.start))
        let shorter = min(a.end.timeIntervalSince(a.start), b.end.timeIntervalSince(b.start))
        guard overlap > 0, shorter > 0 else { return 0 }
        return overlap / shorter
    }
}
