import AppDiagnostics
import Foundation
import LedgerDomain
import Network
@preconcurrency import NearbyInteraction
import Observation
import Security
import UIKit

@MainActor @Observable
final class NearbyChannel: NSObject {
    enum Role {
        case inviter(ledgerName: String)
        case joiner(deviceId: EntityID)
    }

    struct Peer: Identifiable {
        let id: String
        var name: String
        var deviceId: EntityID?
        var connected = false
        var distance: Float?
        var invited = false
    }

    struct Offer: Identifiable, Hashable {
        var id: String { token }
        var token: String
        var ledgerName: String
        var inviterName: String
    }

    enum ChannelError: LocalizedError, CustomNSError {
        case notConnected, noIdentity
        static var errorDomain: String { "Nyatabi.NearbyChannelError" }
        var errorCode: Int { self == .notConnected ? 1 : 2 }
        var errorDescription: String? {
            String(localized: "Couldn't connect to a nearby iPhone. Keep the phones nearby, check local network access in Settings, and try again.")
        }
    }

    #if DEV
    static let serviceType = "_nyatabi-dev-join._tcp"
    #else
    static let serviceType = "_nyatabi-join._tcp"
    #endif
    static let touchDistance: Float = 0.10
    static let touchHold: Duration = .milliseconds(500)
    static let retryDelay: Duration = .seconds(2)

    #if targetEnvironment(simulator) && DEBUG
    let supportsUWB = PromoScene.launched != nil
    #elseif targetEnvironment(simulator)
    // The simulator claims precise ranging and then reports 0 m, which would auto-send every invite.
    let supportsUWB = false
    #else
    let supportsUWB = NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
    #endif
    private(set) var peers: [Peer] = []
    var offer: Offer?
    private(set) var message: String?
    @ObservationIgnored var onTouch: ((String) -> Void)?

    @ObservationIgnored private let role: Role
    @ObservationIgnored private let displayName: String
    @ObservationIgnored private var started = false
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var endpoints: [String: NWEndpoint] = [:]
    @ObservationIgnored private var connections: [String: NWConnection] = [:]
    @ObservationIgnored private var ranging: [String: NISession] = [:]
    @ObservationIgnored private var closeSince: [String: ContinuousClock.Instant] = [:]

    init(role: Role, displayName: String) {
        self.role = role
        self.displayName = String(displayName.prefix(30))
        super.init()
    }

    func start() {
        #if DEBUG
        if PromoScene.launched != nil { return }
        #endif
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(self, selector: #selector(resume), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(suspend), name: UIApplication.didEnterBackgroundNotification, object: nil)
        resume()
    }

    @objc private func resume() {
        guard started, UIApplication.shared.applicationState != .background else { return }
        suspend()
        switch role {
        case .inviter: startBrowsing()
        case .joiner: startListening()
        }
    }

    func retry() {
        message = nil
        resume()
    }

    private func fail(_ error: Error) {
        message = ChannelError.notConnected.errorDescription
        Task { await NetworkDiagnostics.shared.record(.init("nearby"), phase: "failed", error: error) }
    }

    func stop() {
        started = false
        NotificationCenter.default.removeObserver(self)
        suspend()
    }

    @objc private func suspend() {
        browser?.cancel()
        browser = nil
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        ranging.values.forEach { $0.invalidate() }
        ranging.removeAll()
        closeSince.removeAll()
        endpoints.removeAll()
        peers.removeAll()
    }

    #if DEBUG
    func debugSet(_ peers: [Peer]) { self.peers = peers }
    #endif

    func claimInvite(for peer: String) -> Bool {
        guard let index = peers.firstIndex(where: { $0.id == peer }), peers[index].connected, !peers[index].invited else { return false }
        peers[index].invited = true
        return true
    }

    func releaseInvite(for peer: String) {
        if let index = peers.firstIndex(where: { $0.id == peer }) { peers[index].invited = false }
    }

    func send(invite token: String, ledgerName: String, inviterName: String, to peer: String) throws {
        try send(["kind": "invite", "token": token, "ledgerName": ledgerName, "inviterName": inviterName], to: peer)
    }

    private func startBrowsing() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: Self.parameters(identity: nil))
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                self.browsed(results)
            }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                switch state {
                case .failed(let error), .waiting(let error): self.fail(error)
                case .ready: self.message = nil
                default: break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func browsed(_ results: Set<NWBrowser.Result>) {
        var found: [String: (NWEndpoint, String)] = [:]
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint,
                  case let .bonjour(txt) = result.metadata, let peerName = txt["name"] else { continue }
            found[name] = (result.endpoint, peerName)
        }
        for id in endpoints.keys where found[id] == nil { drop(id) }
        for (id, (endpoint, name)) in found where endpoints[id] == nil {
            endpoints[id] = endpoint
            peers.append(Peer(id: id, name: name))
            connect(id)
        }
    }

    private func connect(_ id: String) {
        guard let endpoint = endpoints[id] else { return }
        let connection = NWConnection(to: endpoint, using: Self.parameters(identity: nil))
        connections[id] = connection
        open(connection, id: id)
    }

    private func drop(_ id: String) {
        endpoints.removeValue(forKey: id)
        connections.removeValue(forKey: id)?.cancel()
        ranging.removeValue(forKey: id)?.invalidate()
        closeSince[id] = nil
        peers.removeAll { $0.id == id }
    }

    private func startListening() {
        guard let identity = Self.identity else { fail(ChannelError.noIdentity); return }
        let listener: NWListener
        do { listener = try NWListener(using: Self.parameters(identity: identity)) }
        catch { fail(error); return }
        listener.service = NWListener.Service(name: UUID().uuidString, type: Self.serviceType, txtRecord: NWTXTRecord(["name": displayName]))
        listener.newConnectionHandler = { [weak self, weak listener] connection in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { connection.cancel(); return }
                self.accepted(connection)
            }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .failed(let error), .waiting(let error): self.fail(error)
                case .ready: self.message = nil
                default: break
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func accepted(_ connection: NWConnection) {
        let id = UUID().uuidString
        connections[id] = connection
        open(connection, id: id)
    }

    private func open(_ connection: NWConnection, id: String) {
        connection.stateUpdateHandler = { state in
            MainActor.assumeIsolated { self.changed(state, of: connection, id: id) }
        }
        connection.start(queue: .main)
    }

    private func changed(_ state: NWConnection.State, of connection: NWConnection, id: String) {
        guard connections[id] === connection else { return }
        switch state {
        case .ready:
            message = nil
            if let index = peers.firstIndex(where: { $0.id == id }) { peers[index].connected = true }
            receive(on: connection, id: id)
            if case let .joiner(deviceId) = role { try? send(["kind": "hello", "device": deviceId.description], to: id) }
            startRanging(id)
        case .waiting(let error), .failed(let error):
            fail(error)
            connection.cancel()
            connections.removeValue(forKey: id)
            ranging.removeValue(forKey: id)?.invalidate()
            closeSince[id] = nil
            guard case .inviter = role, let index = peers.firstIndex(where: { $0.id == id }) else { return }
            peers[index].connected = false
            peers[index].distance = nil
            Task {
                try? await Task.sleep(for: Self.retryDelay)
                if connections[id] == nil, endpoints[id] != nil { connect(id) }
            }
        default:
            break
        }
    }

    private func send(_ message: [String: String], to peer: String) throws {
        guard let connection = connections[peer], connection.state == .ready else { throw ChannelError.notConnected }
        let body = try JSONEncoder().encode(message)
        var frame = withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) }
        frame.append(body)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                self?.releaseInvite(for: peer)
                self?.fail(error)
            }
        })
    }

    private func receive(on connection: NWConnection, id: String) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
            MainActor.assumeIsolated {
                if let error { self.fail(error) }
                guard self.connections[id] === connection, error == nil, let header, header.count == 4 else { return }
                let length = Int(header.reduce(0) { $0 << 8 | UInt32($1) })
                guard length > 0, length <= 64 * 1024 else { return connection.cancel() }
                connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                    MainActor.assumeIsolated {
                        if let error { self.fail(error) }
                        guard self.connections[id] === connection, error == nil, let body else { return }
                        self.received(body, from: id)
                        self.receive(on: connection, id: id)
                    }
                }
            }
        }
    }

    private func received(_ data: Data, from peer: String) {
        guard let message = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        switch message["kind"] {
        case "ni":
            guard let raw = message["token"].flatMap({ Data(base64Encoded: $0) }),
                  let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: raw) else { return }
            ranging[peer]?.run(NINearbyPeerConfiguration(peerToken: token))
        case "hello":
            guard let index = peers.firstIndex(where: { $0.id == peer }) else { return }
            peers[index].deviceId = message["device"].flatMap(EntityID.init)
        case "invite":
            guard case .joiner = role, let token = message["token"] else { return }
            offer = Offer(token: token, ledgerName: message["ledgerName"] ?? "", inviterName: message["inviterName"] ?? "")
        default:
            break
        }
    }

    private func startRanging(_ peer: String) {
        guard supportsUWB else { return }
        let ni = NISession()
        ni.delegate = self
        ranging[peer] = ni
        guard let token = ni.discoveryToken,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else { return }
        try? send(["kind": "ni", "token": data.base64EncodedString()], to: peer)
    }

    private func ranged(_ distance: Float, session ni: NISession) {
        guard let peer = ranging.first(where: { $0.value === ni })?.key,
              let index = peers.firstIndex(where: { $0.id == peer }) else { return }
        peers[index].distance = distance
        guard distance < Self.touchDistance else {
            closeSince[peer] = nil
            return
        }
        let now = ContinuousClock.now
        let since = closeSince[peer] ?? now
        closeSince[peer] = since
        if now - since >= Self.touchHold, !peers[index].invited { onTouch?(peer) }
    }

    // Every install shares this identity, so TLS only stops passive eavesdropping; the invite it carries is single-use and expires in 10 minutes.
    private static let identity: SecIdentity? = {
        guard let url = Bundle.main.url(forResource: "NearbyIdentity", withExtension: "p12"), let data = try? Data(contentsOf: url) else { return nil }
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: "musubicho"] as CFDictionary, &items)
        guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
              let identity = first[kSecImportItemIdentity as String] else { return nil }
        let object = identity as CFTypeRef
        guard CFGetTypeID(object) == SecIdentityGetTypeID() else { return nil }
        return unsafeDowncast(object, to: SecIdentity.self)
    }()

    private static func parameters(identity: SecIdentity?) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        if let identity, let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, secIdentity)
        } else {
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, .main)
        }
        let parameters = NWParameters(tls: tls)
        parameters.includePeerToPeer = true
        return parameters
    }
}

extension NearbyChannel: NISessionDelegate {
    nonisolated func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard let distance = nearbyObjects.first?.distance else { return }
        Task { @MainActor in self.ranged(distance, session: session) }
    }
}
