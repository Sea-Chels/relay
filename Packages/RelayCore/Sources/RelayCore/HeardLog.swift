import Foundation

/// Which phone heard each recent message, with its timing and loudness: for `CrossTalk`, and to check
/// who may correct a message. Kept in memory only.
public struct HeardLog: Sendable {
    /// Cross-talk copies arrive within seconds of each other; older records only slow the comparison.
    public static let limit = 100

    public private(set) var records: [CrossTalk.Heard] = []

    public init() {}

    public mutating func record(_ shared: SharedUtterance) {
        records.append(CrossTalk.Heard(shared))
        if records.count > Self.limit {
            records.removeFirst(records.count - Self.limit)
        }
    }

    public func contains(_ id: UUID) -> Bool {
        records.contains { $0.id == id }
    }

    public func record(for id: UUID) -> CrossTalk.Heard? {
        records.first { $0.id == id }
    }

    /// The phone that heard a message; nil once it's older than the last `limit` messages.
    public func phone(of id: UUID) -> String? {
        record(for: id)?.phone
    }

    /// A message as it's shared, with its timing and loudness when this log still has them.
    public func shared(_ utterance: Utterance, myPhone: String) -> SharedUtterance {
        let known = record(for: utterance.id)
        return SharedUtterance(
            id: utterance.id, phone: known?.phone ?? (utterance.seat == .near ? myPhone : ""),
            speakerName: utterance.speakerName, language: utterance.sourceLanguage, text: utterance.sourceText,
            start: known?.start ?? utterance.spokenAt, end: known?.end ?? utterance.spokenAt,
            level: known?.level ?? AudioMath.silenceDecibels
        )
    }

    /// Messages in `conversation` that are quieter copies of another phone's message.
    public func crossTalk(in conversation: Conversation) -> Set<UUID> {
        CrossTalk.duplicates(in: records).filter(conversation.contains)
    }
}

extension Utterance {
    /// A message shared by a phone, as this phone shows it: its own messages in the near seat.
    public init(_ shared: SharedUtterance, myPhone: String) {
        self.init(
            id: shared.id, seat: shared.phone == myPhone ? .near : .far, sourceLanguage: shared.language,
            sourceText: shared.text, spokenAt: shared.end, speakerName: shared.speakerName,
            speakerColor: shared.speakerColor
        )
    }
}
