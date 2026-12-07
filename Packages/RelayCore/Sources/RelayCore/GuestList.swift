/// Who's in a shared conversation, by link ID: the rules `PeerLink` follows, kept free of networking.
/// A host fills it from join requests its owner allows or declines; a guest holds just its host.
public struct GuestList: Sendable, Equatable {
    /// Host only: phones waiting for the owner to allow or decline them, oldest first.
    public private(set) var requests: [Participant] = []
    /// Phones in the conversation. Only these are sent anything or heard from, besides a join request.
    public private(set) var admitted: Set<String> = []
    /// Host only: phones the owner declined; everything they send is dropped.
    public private(set) var refused: Set<String> = []

    public init() {}

    public func isAdmitted(_ phone: String) -> Bool {
        admitted.contains(phone)
    }

    /// Guest only: the host this phone connected to is the conversation.
    public mutating func trustHost(_ phone: String) {
        admitted.insert(phone)
    }

    /// Host only: a connected phone that isn't in sent `message`. Only an introduction counts, and it
    /// becomes a request under the link ID it came from, never the one it claims. Returns the person
    /// when the request is new, so the owner is told once; a repeat just updates it.
    public mutating func asked(_ message: PeerMessage, from phone: String) -> Participant? {
        guard !admitted.contains(phone), !refused.contains(phone), case .hello(let introduced) = message
        else { return nil }
        let person = Participant(phone: phone, name: introduced.name, language: introduced.language)
        if let index = requests.firstIndex(where: { $0.phone == phone }) {
            requests[index] = person
            return nil
        }
        requests.append(person)
        return person
    }

    /// Host only: lets in someone who asked; nil when they hadn't.
    public mutating func allow(_ phone: String) -> Participant? {
        guard let index = requests.firstIndex(where: { $0.phone == phone }) else { return nil }
        admitted.insert(phone)
        return requests.remove(at: index)
    }

    /// Host only: keeps out someone who asked; false when they hadn't.
    public mutating func decline(_ phone: String) -> Bool {
        guard let index = requests.firstIndex(where: { $0.phone == phone }) else { return false }
        requests.remove(at: index)
        refused.insert(phone)
        return true
    }

    /// Forgets a phone that disconnected. True when it had been in the conversation.
    public mutating func disconnected(_ phone: String) -> Bool {
        requests.removeAll { $0.phone == phone }
        refused.remove(phone)
        return admitted.remove(phone) != nil
    }
}
