@preconcurrency import MultipeerConnectivity
import Observation
import RelayCore
import Synchronization

/// The encrypted, offline link between phones in one conversation: Wi-Fi or Bluetooth directly between
/// phones, no internet, no server. The host advertises under a random ID, only while its code is on
/// screen, and connects only guests who present that code. A connected guest then introduces itself
/// inside the encrypted session and waits until the host's owner lets them in; until then it gets
/// nothing. Guests talk only to the host, which forwards everything between them. Names never appear
/// in what's advertised to nearby devices, or in the invitation, which may not be encrypted.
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
    }

    private(set) var role: Role = .alone
    /// Everyone else in the conversation, by phone, in the order they arrived.
    private(set) var people: [Participant] = []
    /// Host only: people asking to join, until its owner allows or declines them.
    private(set) var requests: [Participant] = []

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
    /// What Multipeer's queue needs to answer an invitation on the spot: the code being shown and the
    /// session to admit guests into. Set only while hosting.
    @ObservationIgnored private let admission = Mutex<(code: String, session: MCSession)?>(nil)
    /// Hosts this guest has an invitation out to, by link ID. A second invitation while one is pending
    /// makes Multipeer drop both.
    @ObservationIgnored private var inviting: Set<String> = []
    /// Peers connected right now, by link ID, whether or not they've been let in.
    private var connected: [String: MCPeerID] = [:]
    /// Peers in the conversation, by link ID: a guest's host, or the guests a host's owner allowed.
    /// Only these are sent anything or heard from, besides a join request.
    private var admitted: Set<String> = []
    /// Host only: connected peers its owner declined; everything they send is dropped.
    @ObservationIgnored private var refused: Set<String> = []

    var isLinked: Bool {
        switch role {
        case .guest: true
        case .hosting: !admitted.isEmpty
        case .alone, .joining, .waiting: false
        }
    }

    func host() {
        leave()
        let code = JoinCode.generate()
        session = makeSession()
        role = .hosting(code: code)
        Diagnostics.link.info("hosting")
        setAdvertising(true)
    }

    /// Host only: nearby phones can find this one, and the code works, only while advertising. The
    /// sharing screen turns it on while the code is showing; people already in stay connected.
    func setAdvertising(_ on: Bool) {
        guard case .hosting(let code) = role, let session else { return }
        guard on != (advertiser != nil) else { return }
        if on {
            let advertiser = MCNearbyServiceAdvertiser(peer: phone, discoveryInfo: nil, serviceType: Self.serviceType)
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
            self.advertiser = advertiser
            admission.withLock { $0 = (code, session) }
        } else {
            admission.withLock { $0 = nil }
            advertiser?.stopAdvertisingPeer()
            advertiser = nil
        }
        Diagnostics.link.info("advertising \(on ? "on" : "off")")
    }

    /// Host only: lets someone who asked into the conversation.
    func allow(_ phone: String) {
        guard case .hosting = role, let index = requests.firstIndex(where: { $0.phone == phone }),
              let peer = connected[phone]
        else { return }
        let person = requests.remove(at: index)
        admitted.insert(phone)
        Diagnostics.link.info("let a guest in, \(self.admitted.count) in")
        // The app sends the newcomer the conversation and everyone already in it first, then everyone
        // else learns about the newcomer.
        onPeerConnected?(peer)
        upsert(person)
        send(.hello(person), to: admittedPeers.filter { $0 != peer })
    }

    /// Host only: keeps someone who asked out. They're told, and anything more from them is dropped.
    func decline(_ phone: String) {
        guard let index = requests.firstIndex(where: { $0.phone == phone }) else { return }
        requests.remove(at: index)
        refused.insert(phone)
        if let peer = connected[phone] { send(.declined, to: [peer]) }
        Diagnostics.link.info("declined a guest")
    }

    func join(code: String) {
        leave()
        session = makeSession()
        let browser = MCNearbyServiceBrowser(peer: phone, serviceType: Self.serviceType)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser
        role = .joining(code: code)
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
        admission.withLock { $0 = nil }
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        session?.disconnect()
        session = nil
        connected = [:]
        admitted = []
        refused = []
        inviting = []
        people = []
        requests = []
        role = .alone
    }

    /// Sends to everyone in the conversation, or to `peers` only.
    func send(_ message: PeerMessage, to peers: [MCPeerID]? = nil) {
        guard let session else { return }
        let targets = peers ?? admittedPeers
        guard !targets.isEmpty else { return }
        do {
            try session.send(try message.encoded(), toPeers: targets, with: .reliable)
        } catch {
            Diagnostics.link.error("send failed: \(error.localizedDescription)")
        }
    }

    private var admittedPeers: [MCPeerID] {
        connected.filter { admitted.contains($0.key) }.map(\.value)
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
            admitted.insert(peer.displayName)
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
            Task {
                try? await Task.sleep(for: Self.retryPause)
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
            requests.removeAll { $0.phone == peer.displayName }
            refused.remove(peer.displayName)
            guard admitted.remove(peer.displayName) != nil else { return }
            Diagnostics.link.info("guest disconnected, \(self.admitted.count) in")
            people.removeAll { $0.phone == peer.displayName }
            send(.left(phone: peer.displayName))
            onGuestLeft?()
        case .alone, .joining:
            break
        }
    }

    private func received(_ data: Data, from peer: MCPeerID) {
        guard let raw = PeerMessage.decode(data) else {
            Diagnostics.link.error("dropped an unreadable message")
            return
        }
        Diagnostics.link.info("received \(raw.kind, privacy: .public)")
        guard admitted.contains(peer.displayName) else {
            asked(raw, from: peer)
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
        case .utterance:
            break
        }
        onMessage?(message)
    }

    /// A host hears only one thing from a phone it hasn't let in: its introduction, which becomes a request.
    private func asked(_ message: PeerMessage, from peer: MCPeerID) {
        guard case .hosting = role, !refused.contains(peer.displayName), case .hello(let introduced) = message
        else { return }
        // The link ID comes from the connection, not the message, so a phone can't pose as another.
        let person = Participant(phone: peer.displayName, name: introduced.name, language: introduced.language)
        if let index = requests.firstIndex(where: { $0.phone == person.phone }) {
            requests[index] = person
        } else {
            requests.append(person)
            onJoinRequest?(person)
        }
    }

    private func found(_ peer: MCPeerID) {
        guard case .joining(let code) = role, let session, let browser,
              inviting.insert(peer.displayName).inserted
        else { return }
        // Every nearby host is asked; only the one showing this code accepts.
        browser.invitePeer(peer, to: session, withContext: Data(code.utf8), timeout: Self.invitationTimeout)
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
        let offered = context.map { String(decoding: $0, as: UTF8.self) }
        let session = admission.withLock { admission in admission?.code == offered ? admission?.session : nil }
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
