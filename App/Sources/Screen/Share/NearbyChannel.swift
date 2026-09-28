import Foundation
@preconcurrency import MultipeerConnectivity
@preconcurrency import NearbyInteraction
import Observation

@MainActor @Observable
final class NearbyChannel: NSObject {
    enum Role {
        case inviter(ledgerName: String)
        case joiner
    }

    struct Peer: Identifiable {
        var id: MCPeerID { peerID }
        let peerID: MCPeerID
        var distance: Float?
        var invited = false
    }

    struct Offer: Identifiable, Hashable {
        var id: String { token }
        var token: String
        var ledgerName: String
        var inviterName: String
    }

    static let serviceType = "musubicho-join"
    static let touchDistance: Float = 0.15

    #if targetEnvironment(simulator)
    // The simulator claims precise ranging and then reports 0 m, which would auto-send every invite.
    let supportsUWB = false
    #else
    let supportsUWB = NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
    #endif
    private(set) var peers: [Peer] = []
    var offer: Offer?
    @ObservationIgnored var onTouch: ((MCPeerID) -> Void)?

    @ObservationIgnored private let role: Role
    @ObservationIgnored private let me: MCPeerID
    // MCSession is thread-safe but predates Sendable; the advertiser delegate must hand it back off the main actor.
    @ObservationIgnored nonisolated(unsafe) private let session: MCSession
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var ranging: [MCPeerID: NISession] = [:]

    init(role: Role, displayName: String) {
        self.role = role
        me = MCPeerID(displayName: String(displayName.prefix(30)))
        session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        super.init()
        session.delegate = self
    }

    func start() {
        switch role {
        case .inviter:
            let browser = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
            browser.delegate = self
            browser.startBrowsingForPeers()
            self.browser = browser
        case .joiner:
            let advertiser = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: Self.serviceType)
            advertiser.delegate = self
            advertiser.startAdvertisingPeer()
            self.advertiser = advertiser
        }
    }

    func stop() {
        browser?.stopBrowsingForPeers()
        advertiser?.stopAdvertisingPeer()
        ranging.values.forEach { $0.invalidate() }
        ranging.removeAll()
        session.disconnect()
        peers.removeAll()
    }

    func claimInvite(for peer: MCPeerID) -> Bool {
        guard let index = peers.firstIndex(where: { $0.peerID == peer }), !peers[index].invited else { return false }
        peers[index].invited = true
        return true
    }

    func releaseInvite(for peer: MCPeerID) {
        if let index = peers.firstIndex(where: { $0.peerID == peer }) { peers[index].invited = false }
    }

    func send(invite token: String, ledgerName: String, inviterName: String, to peer: MCPeerID) throws {
        try send(["kind": "invite", "token": token, "ledgerName": ledgerName, "inviterName": inviterName], to: peer)
    }

    private func send(_ message: [String: String], to peer: MCPeerID) throws {
        try session.send(try JSONEncoder().encode(message), toPeers: [peer], with: .reliable)
    }

    private func connected(_ peer: MCPeerID) {
        if case .inviter = role, !peers.contains(where: { $0.peerID == peer }) { peers.append(Peer(peerID: peer)) }
        guard supportsUWB else { return }
        let ni = NISession()
        ni.delegate = self
        ranging[peer] = ni
        guard let token = ni.discoveryToken,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else { return }
        try? send(["kind": "ni", "token": data.base64EncodedString()], to: peer)
    }

    private func disconnected(_ peer: MCPeerID) {
        peers.removeAll { $0.peerID == peer }
        ranging.removeValue(forKey: peer)?.invalidate()
    }

    private func received(_ data: Data, from peer: MCPeerID) {
        guard let message = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        switch message["kind"] {
        case "ni":
            guard let raw = message["token"].flatMap({ Data(base64Encoded: $0) }),
                  let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: raw) else { return }
            ranging[peer]?.run(NINearbyPeerConfiguration(peerToken: token))
        case "invite":
            guard case .joiner = role, let token = message["token"] else { return }
            offer = Offer(token: token, ledgerName: message["ledgerName"] ?? "", inviterName: message["inviterName"] ?? peer.displayName)
        default:
            break
        }
    }

    private func ranged(_ distance: Float, session ni: NISession) {
        guard let peer = ranging.first(where: { $0.value === ni })?.key,
              let index = peers.firstIndex(where: { $0.peerID == peer }) else { return }
        peers[index].distance = distance
        if distance < Self.touchDistance, !peers[index].invited { onTouch?(peer) }
    }
}

extension NearbyChannel: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            switch state {
            case .connected: self.connected(peerID)
            case .notConnected: self.disconnected(peerID)
            default: break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in self.received(data, from: peerID) }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: (any Error)?) {}
}

extension NearbyChannel: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard case let .inviter(ledgerName) = self.role else { return }
            let context = try? JSONEncoder().encode(["ledgerName": ledgerName, "inviterName": self.me.displayName])
            browser.invitePeer(peerID, to: self.session, withContext: context, timeout: 30)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

extension NearbyChannel: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?,
                                invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        invitationHandler(true, session)
    }
}

extension NearbyChannel: NISessionDelegate {
    nonisolated func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard let distance = nearbyObjects.first?.distance else { return }
        Task { @MainActor in self.ranged(distance, session: session) }
    }
}
