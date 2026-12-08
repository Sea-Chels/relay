@preconcurrency import MultipeerConnectivity
import Observation
import RelayCore
import Synchronization

/// The encrypted, offline link between phones in one conversation: Wi-Fi or Bluetooth directly between
/// phones, no internet, no server. The host advertises under a random ID, only while its code is on
/// screen, and connects only guests who prove they have that code (see `JoinKey`: the code itself is
/// never sent, and every message is sealed with a key made from it). A connected guest then introduces
/// itself and waits until the host's owner lets them in; until then it gets nothing. Guests talk only to
/// the host, which forwards everything between them. Names never appear in what's advertised to nearby
/// devices, or in the invitation, which may not be encrypted.
@MainActor
@Observable
final class PeerLink: NSObject {
    enum Role: Equatable {
        case alone
        case hosting(code: String)
        /// Looking for the host whose code was entered.
        case joining(code: String)
        /// Connected to the host; waiting for its owner to let this phone in.
        case waiting
        case guest
    }

    enum JoinFailure: Error {
        /// No host accepted the code in time.
        case notFound
        /// The host's owner didn't let this phone in.
        case declined

        var notice: String {
            switch self {
            case .notFound: "Couldn't find a conversation with that code nearby."
            case .declined: "The host didn't let you in."
            }
        }
    }

    private(set) var role: Role = .alone
    /// Everyone else in the conversation, by phone, in the order they arrived.
    private(set) var people: [Participant] = []
    /// Host only: people asking to join, until its owner allows or declines them.
    var requests: [Participant] { guests.requests }

    typealias Peer = MCPeerID

    @ObservationIgnored var onMessage: ((PeerMessage) -> Void)?
    /// A guest reached this host (send it the conversation so far), or this guest reached its host.
    @ObservationIgnored var onPeerConnected: ((Peer) -> Void)?
    /// Host only: someone asked to join (see `requests`).
    @ObservationIgnored var onJoinRequest: ((Participant) -> Void)?
    /// This guest lost its host.
    @ObservationIgnored var onDisconnected: (() -> Void)?
    /// A guest left this host.
    @ObservationIgnored var onGuestLeft: (() -> Void)?
    @ObservationIgnored var onJoinFailed: ((JoinFailure) -> Void)?

    /// Bonjour type; must match `NSBonjourServices` in Info.plist.
    static let serviceType = "relay-chat"
    private static let joinPatience: Duration = .seconds(20)
    private static let invitationTimeout: TimeInterval = 10
    /// Before asking a host again after a failed connection attempt, so a flaky radio can settle.
    private static let retryPause: Duration = .seconds(1)

    /// Random per launch, so nothing advertised identifies the person or the phone.
    let phone = MCPeerID(displayName: String(UUID().uuidString.prefix(8)))
    @ObservationIgnored private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var joinDeadline: Task<Void, Never>?
    /// What Multipeer's queue needs to answer an invitation on the spot: the key from the code being shown,
    /// this host's link ID, and the session to admit guests into. Set only while hosting.
    @ObservationIgnored private let admission = Mutex<(key: JoinKey, host: String, session: MCSession)?>(nil)
    /// Made from the code once hosting or joining; seals and opens every message.
    @ObservationIgnored private var key: JoinKey?
    /// Host only: what the sharing screen asked for while the key was still being made.
    @ObservationIgnored private var wantsAdvertising = false
    /// Hosts this guest has an invitation out to, by link ID. A second invitation while one is pending
    /// makes Multipeer drop both.
    @ObservationIgnored private var inviting: Set<String> = []
    /// Guest only: invitations to ask again after a failed connection attempt, by link ID.
    @ObservationIgnored private var retries: [String: Task<Void, Never>] = [:]
    /// Peers connected right now, by link ID, whether or not they've been let in.
    private var connected: [String: MCPeerID] = [:]
    /// Who's in: a guest's host, or the guests a host's owner allowed, plus a host's pending requests.
    private var guests = GuestList()

    var isLinked: Bool {
        switch role {
        case .guest: true
        case .hosting: !guests.admitted.isEmpty
        case .alone, .joining, .waiting: false
        }
    }

    /// Guest only: the link ID of the phone hosting, so its owner can be pointed out.
    var hostPhone: String? {
        guard case .guest = role else { return nil }
        return guests.admitted.first
    }

    func host() {
        leave()
        let code = JoinCode.generate()
        session = makeSession()
        role = .hosting(code: code)
        wantsAdvertising = true
        Diagnostics.link.info("hosting")
        Task {
            let key = await Self.key(for: code)
            guard role == .hosting(code: code) else { return }
            self.key = key
            setAdvertising(wantsAdvertising)
        }
    }

    /// Stretching the code takes a moment (see `JoinKey.iterations`), so it happens off the main actor.
    @concurrent private static func key(for code: String) async -> JoinKey {
        JoinKey(code: code)
    }

    /// Host only: nearby phones can find this one, and the code works, only while advertising. The
    /// sharing screen turns it on while the code is showing; people already in stay connected.
    func setAdvertising(_ on: Bool) {
        guard case .hosting = role, let session else { return }
        wantsAdvertising = on
        guard let key, on != (advertiser != nil) else { return }
        if on {
            let advertiser = MCNearbyServiceAdvertiser(peer: phone, discoveryInfo: nil, serviceType: Self.serviceType)
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
            self.advertiser = advertiser
            let host = phone.displayName
            admission.withLock { $0 = (key, host, session) }
        } else {
            admission.withLock { $0 = nil }
            advertiser?.stopAdvertisingPeer()
            advertiser = nil
        }
        Diagnostics.link.info("advertising \(on ? "on" : "off")")
    }

    /// Host only: lets someone who asked into the conversation.
    func allow(_ phone: String) {
        guard case .hosting = role, let peer = connected[phone], let person = guests.allow(phone) else { return }
        Diagnostics.link.info("let a guest in, \(self.guests.admitted.count) in")
        // The app sends the newcomer the conversation and everyone already in it first, then everyone
        // else learns about the newcomer.
        onPeerConnected?(peer)
        upsert(person)
        send(.hello(person), to: admittedPeers.filter { $0 != peer })
    }

    /// Host only: keeps someone who asked out. They're told, and anything more from them is dropped.
    func decline(_ phone: String) {
        guard guests.decline(phone) else { return }
        if let peer = connected[phone] { send(.declined, to: [peer]) }
        Diagnostics.link.info("declined a guest")
    }

    func join(code: String) {
        leave()
        session = makeSession()
        role = .joining(code: code)
        Task {
            let key = await Self.key(for: code)
            guard role == .joining(code: code) else { return }
            self.key = key
            let browser = MCNearbyServiceBrowser(peer: phone, serviceType: Self.serviceType)
            browser.delegate = self
            browser.startBrowsingForPeers()
            self.browser = browser
        }
        joinDeadline = Task {
            try? await Task.sleep(for: Self.joinPatience)
            guard !Task.isCancelled, case .joining = role else { return }
            Diagnostics.link.info("no host accepted the code")
            leave()
            onJoinFailed?(.notFound)
        }
        Diagnostics.link.info("looking for host")
    }

    func leave() {
        joinDeadline?.cancel()
        joinDeadline = nil
        for retry in retries.values { retry.cancel() }
        retries = [:]
        admission.withLock { $0 = nil }
        key = nil
        wantsAdvertising = false
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        session?.disconnect()
        session = nil
        connected = [:]
        guests = GuestList()
        inviting = []
        people = []
        role = .alone
    }

    /// Sends to everyone in the conversation, or to `peers` only.
    func send(_ message: PeerMessage, to peers: [MCPeerID]? = nil) {
        guard let session, let key else { return }
        let targets = peers ?? admittedPeers
        guard !targets.isEmpty else { return }
        do {
            try session.send(try key.seal(try message.encoded()), toPeers: targets, with: .reliable)
        } catch {
            Diagnostics.link.error("send failed: \(error.localizedDescription)")
        }
    }

    private var admittedPeers: [MCPeerID] {
        connected.filter { guests.isAdmitted($0.key) }.map(\.value)
    }

    private func upsert(_ person: Participant) {
        if let index = people.firstIndex(where: { $0.phone == person.phone }) {
            people[index] = person
        } else {
            people.append(person)
        }
    }

    private func makeSession() -> MCSession {
        let session = MCSession(peer: phone, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        return session
    }

    // MARK: Events, on the main actor

    private func peerConnected(_ peer: MCPeerID) {
        inviting.remove(peer.displayName)
        connected[peer.displayName] = peer
        switch role {
        case .joining:
            joinDeadline?.cancel()
            browser?.stopBrowsingForPeers()
            browser = nil
            guests.trustHost(peer.displayName)
            role = .waiting
            Diagnostics.link.info("connected, waiting to be let in")
            onPeerConnected?(peer)
        case .hosting:
            Diagnostics.link.info("a phone connected and is asking to join")
        case .alone, .waiting, .guest:
            break
        }
    }

    private func peerDisconnected(_ peer: MCPeerID) {
        if inviting.remove(peer.displayName) != nil, case .joining = role {
            Diagnostics.link.info("connection attempt failed, asking again")
            retries[peer.displayName]?.cancel()
            retries[peer.displayName] = Task {
                try? await Task.sleep(for: Self.retryPause)
                guard !Task.isCancelled else { return }
                retries[peer.displayName] = nil
                found(peer)
            }
            return
        }
        guard connected.removeValue(forKey: peer.displayName) != nil else { return }
        switch role {
        case .guest, .waiting:
            Diagnostics.link.info("host disconnected")
            leave()
            onDisconnected?()
        case .hosting:
            guard guests.disconnected(peer.displayName) else { return }
            Diagnostics.link.info("guest disconnected, \(self.guests.admitted.count) in")
            people.removeAll { $0.phone == peer.displayName }
            send(.left(phone: peer.displayName))
            onGuestLeft?()
        case .alone, .joining:
            break
        }
    }

    private func received(_ data: Data, from peer: MCPeerID) {
        guard let opened = key?.open(data) else {
            Diagnostics.link.error("dropped a message not sealed with this conversation's code")
            if role == .waiting || role == .guest, guests.isAdmitted(peer.displayName) {
                // Whoever accepted the invitation doesn't have the code: not the host it should have been.
                leave()
                onJoinFailed?(.notFound)
            }
            return
        }
        guard let raw = PeerMessage.decode(opened) else {
            Diagnostics.link.error("dropped an unreadable message")
            return
        }
        Diagnostics.link.info("received \(raw.kind, privacy: .public)")
        guard guests.isAdmitted(peer.displayName) else {
            if case .hosting = role, let person = guests.asked(raw, from: peer.displayName) {
                onJoinRequest?(person)
            }
            return
        }
        let isHost = if case .hosting = role { true } else { false }
        guard let message = PeerRouting.accept(raw, from: peer.displayName, as: isHost ? .host : .guest) else {
            Diagnostics.link.error("dropped a \(raw.kind, privacy: .public) a guest may not send")
            return
        }
        if isHost {
            // Forward to the other guests; they aren't connected to each other.
            send(message, to: admittedPeers.filter { $0 != peer })
        }
        switch message {
        case .hello(let participant):
            upsert(participant)
        case .left(let phone):
            people.removeAll { $0.phone == phone }
        case .declined:
            Diagnostics.link.info("the host didn't let this phone in")
            leave()
            onJoinFailed?(.declined)
            return
        case .conversation:
            if role == .waiting {
                role = .guest
                Diagnostics.link.info("let in")
            }
        case .utterance, .correction:
            break
        }
        onMessage?(message)
    }

    private func found(_ peer: MCPeerID) {
        guard case .joining = role, let session, let browser, let key,
              inviting.insert(peer.displayName).inserted
        else { return }
        // Every nearby host is asked; only the one showing this code accepts.
        let invitation = key.invitation(guest: phone.displayName, host: peer.displayName)
        browser.invitePeer(peer, to: session, withContext: invitation, timeout: Self.invitationTimeout)
    }
}

private extension PeerMessage {
    /// For logs: what kind of message, never what it says.
    var kind: String {
        switch self {
        case .hello: "hello"
        case .left: "left"
        case .declined: "declined"
        case .conversation(_, _, let history): "conversation of \(history.count)"
        case .utterance: "message"
        case .correction: "correction"
        }
    }
}

// Multipeer calls these on its own queues; each hops to the main actor.
extension PeerLink: MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            guard session === self.session else { return }
            switch state {
            case .connected: peerConnected(peerID)
            case .notConnected: peerDisconnected(peerID)
            case .connecting: break
            @unknown default: break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            guard session === self.session else { return }
            received(data, from: peerID)
        }
    }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let guest = peerID.displayName
        let session = admission.withLock { admission in
            guard let admission, let context, admission.key.accepts(context, guest: guest, host: admission.host) else { return nil as MCSession? }
            return admission.session
        }
        if session == nil { Diagnostics.link.info("declined a join with the wrong code") }
        invitationHandler(session != nil, session)
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: any Error) {
        Diagnostics.link.error("couldn't advertise: \(error.localizedDescription)")
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in found(peerID) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: any Error) {
        Diagnostics.link.error("couldn't browse: \(error.localizedDescription)")
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(
        _ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress
    ) {}
    nonisolated func session(
        _ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID,
        at localURL: URL?, withError error: (any Error)?
    ) {}
}
