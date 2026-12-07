@preconcurrency import MultipeerConnectivity
import Observation
import RelayCore
import Synchronization

/// The encrypted, offline link between phones in one conversation: Wi-Fi or Bluetooth directly between
/// phones, no internet, no server. The host advertises under a random ID and lets in only guests who
/// present the join code it shows. Guests connect to the host, which forwards everything between them.
/// Names travel only inside the encrypted session, never in what's advertised to nearby devices.
@MainActor
@Observable
final class PeerLink: NSObject {
    enum Role: Equatable {
        case alone
        case hosting(code: String)
        /// Looking for the host whose code was entered.
        case joining(code: String)
        case guest
    }

    enum JoinFailure: Error {
        /// No host accepted the code in time.
        case notFound
    }

    private(set) var role: Role = .alone
    /// Everyone else in the conversation, by phone, in the order they arrived.
    private(set) var people: [Participant] = []

    typealias Peer = MCPeerID

    @ObservationIgnored var onMessage: ((PeerMessage) -> Void)?
    /// A guest reached this host (send it the conversation so far), or this guest reached its host.
    @ObservationIgnored var onPeerConnected: ((Peer) -> Void)?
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
    /// Peers connected right now, by link ID.
    private var connected: [String: MCPeerID] = [:]

    var isLinked: Bool {
        switch role {
        case .guest: true
        case .hosting: !connected.isEmpty
        case .alone, .joining: false
        }
    }

    func host() {
        leave()
        let code = JoinCode.generate()
        let session = makeSession()
        let advertiser = MCNearbyServiceAdvertiser(peer: phone, discoveryInfo: nil, serviceType: Self.serviceType)
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.session = session
        self.advertiser = advertiser
        admission.withLock { $0 = (code, session) }
        role = .hosting(code: code)
        Diagnostics.link.info("hosting")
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
        inviting = []
        people = []
        role = .alone
    }

    /// Sends to everyone, or to `peers` only.
    func send(_ message: PeerMessage, to peers: [MCPeerID]? = nil) {
        guard let session else { return }
        let targets = peers ?? Array(connected.values)
        guard !targets.isEmpty else { return }
        do {
            try session.send(try message.encoded(), toPeers: targets, with: .reliable)
        } catch {
            Diagnostics.link.error("send failed: \(error.localizedDescription)")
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
            role = .guest
            Diagnostics.link.info("joined")
            onPeerConnected?(peer)
        case .hosting:
            Diagnostics.link.info("guest connected, \(self.connected.count) connected")
            onPeerConnected?(peer)
        case .alone, .guest:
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
        case .guest:
            Diagnostics.link.info("host disconnected")
            leave()
            onDisconnected?()
        case .hosting:
            Diagnostics.link.info("guest disconnected, \(self.connected.count) connected")
            people.removeAll { $0.phone == peer.displayName }
            send(.left(phone: peer.displayName))
            onGuestLeft?()
        case .alone, .joining:
            break
        }
    }

    private func received(_ data: Data, from peer: MCPeerID) {
        guard let message = PeerMessage.decode(data) else {
            Diagnostics.link.error("dropped an unreadable message")
            return
        }
        Diagnostics.link.info("received \(message.kind, privacy: .public)")
        if case .hosting = role {
            // Forward to the other guests; they aren't connected to each other.
            send(message, to: connected.values.filter { $0 != peer })
        }
        switch message {
        case .hello(let participant):
            if let index = people.firstIndex(where: { $0.phone == participant.phone }) {
                people[index] = participant
            } else {
                people.append(participant)
            }
        case .left(let phone):
            people.removeAll { $0.phone == phone }
        case .conversation, .utterance:
            break
        }
        onMessage?(message)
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
