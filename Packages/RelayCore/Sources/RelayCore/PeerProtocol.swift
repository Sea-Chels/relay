import Foundation

/// A person in a multi-phone conversation, as their phone introduces them.
public struct Participant: Codable, Sendable, Equatable {
    /// The phone's random link ID: stable for a session, never the person's name or the device's.
    public let phone: String
    public let name: String
    public let language: LanguageID
    /// Nil when they haven't picked one, or their phone's build predates colors.
    public let color: PersonColor?

    public init(phone: String, name: String, language: LanguageID, color: PersonColor? = nil) {
        self.phone = phone
        self.name = name
        self.language = language
        self.color = color
    }

    /// The same person, under the link ID `phone`.
    func at(_ phone: String) -> Participant {
        Participant(phone: phone, name: name, language: language, color: color)
    }
}

/// A message as one phone shares it with the others. Times and level let every phone apply the same
/// `CrossTalk` rule when several phones heard the same speech.
public struct SharedUtterance: Codable, Sendable, Equatable {
    public let id: UUID
    /// The phone that heard it (see `Participant.phone`); messages are relayed, so the sender isn't enough.
    public let phone: String
    public let speakerName: String?
    /// The speaker's color, sent with their name.
    public let speakerColor: PersonColor?
    public let language: LanguageID
    public let text: String
    public let start: Date
    public let end: Date
    /// See `AudioMath.speechLevel`.
    public let level: Float

    public init(
        id: UUID, phone: String, speakerName: String?, speakerColor: PersonColor? = nil, language: LanguageID,
        text: String, start: Date, end: Date, level: Float
    ) {
        self.id = id
        self.phone = phone
        self.speakerName = speakerName
        self.speakerColor = speakerColor
        self.language = language
        self.text = text
        self.start = start
        self.end = end
        self.level = level
    }
}

/// A fix to a message's text, from the phone that heard it.
public struct Correction: Codable, Sendable, Equatable {
    public let id: UUID
    /// The phone sending it (see `Participant.phone`); a host stamps this, like `SharedUtterance.phone`.
    public let phone: String
    public let text: String

    public init(id: UUID, phone: String, text: String) {
        self.id = id
        self.phone = phone
        self.text = text
    }

    /// Only the phone that heard a message may correct it. `owner` is that phone, nil when unknown:
    /// unknown is refused.
    public func isAllowed(owner: String?) -> Bool {
        owner == phone
    }

    /// Whose messages this phone may edit. Alone, it heard every message; linked, only its owner's.
    public static func editableSeats(linked: Bool) -> Set<Seat> {
        linked ? [.near] : Set(Seat.allCases)
    }
}

/// Everything phones say to each other. Sent only inside the encrypted session.
public enum PeerMessage: Codable, Sendable, Equatable {
    /// Sent on connecting, and again when the name or language changes. The host relays guests' hellos.
    case hello(Participant)
    /// Host to guests when someone leaves.
    case left(phone: String)
    /// Host to a phone that asked to join and wasn't let in.
    case declined
    /// Host to a guest that just joined: the conversation to join, with what was said so far.
    case conversation(id: UUID, createdAt: Date, history: [SharedUtterance])
    case utterance(SharedUtterance)
    case correction(Correction)

    /// Bumped on any change a phone running an older build couldn't read. Not for added optional fields
    /// (the person colors): older builds skip keys they don't know, and newer ones read a missing key as nil.
    public static let version = 3

    private struct Envelope: Codable {
        let version: Int
        let message: PeerMessage
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(Envelope(version: Self.version, message: self))
    }

    /// Nil for anything unreadable or from a different protocol version: a peer's bad data is dropped,
    /// never fatal.
    public static func decode(_ data: Data) -> PeerMessage? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.version == version
        else { return nil }
        return envelope.message
    }
}

/// The secret a guest proves they're in the room with: shown by the host as a QR code and as text.
public enum JoinCode {
    /// No 0/O or 1/I/L, so it reads aloud and types without mix-ups.
    public static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let length = 6
    /// The QR code holds a link (`relay-chat://join/K7M2QX`) that the Camera app offers to open in Relay.
    /// The scheme is registered in project.yml; it's distinctive because two apps claiming one scheme
    /// makes iOS pick either.
    public static let linkScheme = "relay-chat"
    public static let linkPrefix = "\(linkScheme)://join/"
    /// Older QR codes held this prefix and the code.
    static let legacyPrefix = "relay-join:"

    public static func link(for code: String) -> String {
        linkPrefix + code
    }

    /// The code in a link Relay was asked to open; nil for any other link.
    public static func parseLink(_ link: String) -> String? {
        guard link.lowercased().hasPrefix(linkPrefix) else { return nil }
        return parse(String(link.dropFirst(linkPrefix.count)))
    }

    public static func generate<Generator: RandomNumberGenerator>(using generator: inout Generator) -> String {
        String((0..<length).map { _ in alphabet[Int.random(in: alphabet.indices, using: &generator)] })
    }

    public static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        return generate(using: &generator)
    }

    /// The code in typed or scanned text, including a pasted or scanned link: case, spaces and dashes are
    /// forgiven; nil when it can't be one.
    public static func parse(_ text: String) -> String? {
        if let code = parseLink(text) { return code }
        let body = text.hasPrefix(legacyPrefix) ? String(text.dropFirst(legacyPrefix.count)) : text
        let code = body.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard code.count == length, code.allSatisfy(alphabet.contains) else { return nil }
        return code
    }
}

/// What a phone does with a message from a phone already in the conversation. Guests trust their host;
/// a host trusts guests only to introduce themselves and say things, and never to say who they are.
public enum PeerRouting {
    public enum Role: Sendable {
        case host, guest
    }

    /// The message to act on (and, for a host, forward), or nil to drop it. A host stamps `sender`, the
    /// link ID of the connection the message came in on, over whatever phone the guest claimed, so no
    /// guest can speak as someone else.
    public static func accept(_ message: PeerMessage, from sender: String, as role: Role) -> PeerMessage? {
        guard role == .host else { return message }
        switch message {
        case .hello(let participant):
            return .hello(participant.at(sender))
        case .utterance(let shared):
            return .utterance(shared.from(sender))
        case .correction(let correction):
            return .correction(Correction(id: correction.id, phone: sender, text: correction.text))
        case .left, .declined, .conversation:
            return nil
        }
    }
}

extension SharedUtterance {
    /// Live messages are sent within seconds of being said; one that seems later than this came from a
    /// phone whose clock is behind.
    public static let deliveryAllowance: TimeInterval = 10

    /// The message on this phone's clock, received at `now`. Another phone's clock can be off: one ending
    /// in the future, or more than `allowedDelay` ago, is taken as just said, keeping its length, so it
    /// sorts where it was heard and can't hold off auto-delete. Pass `.infinity` for history, which is
    /// only ever corrected out of the future.
    public func onLocalClock(receivedAt now: Date, allowedDelay: TimeInterval) -> SharedUtterance {
        let lateness = now.timeIntervalSince(end)
        guard lateness < 0 || lateness > allowedDelay else { return self }
        return SharedUtterance(
            id: id, phone: phone, speakerName: speakerName, speakerColor: speakerColor, language: language,
            text: text, start: start.addingTimeInterval(lateness), end: now, level: level
        )
    }

    /// The same message, attributed to `phone`.
    func from(_ phone: String) -> SharedUtterance {
        SharedUtterance(
            id: id, phone: phone, speakerName: speakerName, speakerColor: speakerColor, language: language,
            text: text, start: start, end: end, level: level
        )
    }
}
