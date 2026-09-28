import Foundation
import LedgerDomain
import LedgerPersistence

final class FakeRelay: @unchecked Sendable {
    struct StoredAction {
        var id: String
        var ledgerId: String
        var entity: String
        var entityId: String
        var payload: String
        var actorId: String
        var seq: Int64
    }

    private let lock = NSLock()
    let host = "relay-\(EntityID().description.lowercased()).test"
    var baseURL: URL { URL(string: "http://\(host)")! }
    private var devices: [String: String] = [:]
    private var members: [String: [String: Bool]] = [:]
    private var log: [String: [StoredAction]] = [:]
    private var invites: [String: String] = [:]
    var offline = false
    var rejectedIds: Set<String> = []
    var forcedPushStatus: Int?
    var requests: [String] = []

    private static let registry = NSLock()
    nonisolated(unsafe) private static var relays: [String: FakeRelay] = [:]

    init() {
        Self.registry.withLock { Self.relays[host] = self }
    }

    static func relay(for request: URLRequest) -> FakeRelay? {
        registry.withLock { request.url?.host.flatMap { relays[$0] } }
    }

    var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeRelayProtocol.self]
        return URLSession(configuration: configuration)
    }

    func withState<T>(_ body: (FakeRelay) -> T) -> T { lock.withLock { body(self) } }

    func revokeAllTokens() { withState { $0.devices.removeAll() } }

    func remove(device: EntityID, from ledger: EntityID) { withState { $0.members[ledger.description.lowercased()]?[device.description.lowercased()] = false } }

    func handle(_ request: URLRequest) throws -> (Int, Data) {
        try lock.withLock {
            requests.append("\(request.httpMethod ?? "GET") \(request.url!.path)")
            if offline { throw URLError(.notConnectedToInternet) }
            let parts = request.url!.path.split(separator: "/").map(String.init)
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let method = request.httpMethod ?? "GET"
            if method == "POST", parts == ["api", "devices"] {
                let actor = (body["actorId"] as! String).lowercased()
                if devices.values.contains(actor) { return error(409, "DEVICE_EXISTS") }
                let token = EntityID().description
                devices[token] = actor
                return ok(201, ["token": token])
            }
            guard let auth = request.value(forHTTPHeaderField: "Authorization"), auth.hasPrefix("Bearer "),
                  let device = devices[String(auth.dropFirst(7))] else { return error(401, "UNAUTHORIZED") }
            if method == "POST", parts.count == 4, parts[1] == "invites", parts[3] == "redeem" {
                guard let ledger = invites[parts[2]] else { return error(410, "INVITE_GONE") }
                members[ledger, default: [:]][device] = true
                return ok(200, ["ledgerId": ledger])
            }
            guard parts.count >= 3, parts[1] == "ledgers" else { return error(404, "NOT_FOUND") }
            let ledger = parts[2].lowercased()
            if method == "PUT", parts.count == 3 {
                if members[ledger] == nil {
                    members[ledger] = [device: true]
                    return ok(201, ["ledgerId": ledger])
                }
                return members[ledger]?[device] == true ? ok(200, ["ledgerId": ledger]) : error(403, "NOT_MEMBER")
            }
            guard members[ledger]?[device] == true else { return error(403, "NOT_MEMBER") }
            switch (method, parts.count > 3 ? parts[3] : "") {
            case ("POST", "actions"):
                if let forcedPushStatus { return error(forcedPushStatus, "FORCED") }
                let batch = body["actions"] as! [[String: Any]]
                if batch.contains(where: { rejectedIds.contains($0["id"] as! String) }) { return error(422, "VALIDATION_FAILED") }
                var accepted: [[String: Any]] = []
                for item in batch {
                    let id = item["id"] as! String
                    if let known = log[ledger, default: []].first(where: { $0.id == id }) {
                        accepted.append(["id": id, "seq": known.seq])
                        continue
                    }
                    let seq = Int64(log[ledger, default: []].count + 1)
                    let payload = String(decoding: try JSONSerialization.data(withJSONObject: item["payload"]!, options: [.sortedKeys]), as: UTF8.self)
                    log[ledger, default: []].append(StoredAction(id: id, ledgerId: ledger, entity: item["entity"] as! String,
                                                                 entityId: (item["entityId"] as! String).lowercased(), payload: payload, actorId: device, seq: seq))
                    accepted.append(["id": id, "seq": seq])
                }
                return ok(200, ["accepted": accepted])
            case ("GET", "actions"):
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let after = Int64(query.first { $0.name == "after" }?.value ?? "0") ?? 0
                let limit = Int(query.first { $0.name == "limit" }?.value ?? "500") ?? 500
                let rows = log[ledger, default: []].filter { $0.seq > after }
                let page = rows.prefix(limit).map { row -> [String: Any] in
                    ["id": row.id, "ledgerId": row.ledgerId, "entity": row.entity, "entityId": row.entityId,
                     "payload": row.payload, "actorId": row.actorId, "serverSeq": row.seq]
                }
                return ok(200, ["actions": page, "lastSeq": log[ledger, default: []].count, "hasMore": rows.count > limit])
            case ("POST", "invites"):
                let token = "invite-\(EntityID().description)"
                invites[token] = ledger
                return ok(201, ["token": token, "expiresAt": "2026-10-05T00:00:00.000Z"])
            case ("DELETE", "invites"):
                invites = invites.filter { $0.value != ledger }
                return (204, Data())
            case ("GET", "members"):
                let list = (members[ledger] ?? [:]).filter(\.value).keys.sorted().map { ["deviceId": $0, "joinedAt": "2026-09-28T00:00:00.000Z"] }
                return ok(200, list)
            case ("DELETE", "members"):
                members[ledger]?[parts[4].lowercased()] = false
                return (204, Data())
            default:
                return error(404, "NOT_FOUND")
            }
        }
    }

    private func ok(_ status: Int, _ data: Any) -> (Int, Data) {
        (status, try! JSONSerialization.data(withJSONObject: ["data": data]))
    }

    private func error(_ status: Int, _ code: String) -> (Int, Data) {
        (status, try! JSONSerialization.data(withJSONObject: ["error": ["code": code, "message": code]]))
    }
}

final class FakeRelayProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { FakeRelay.relay(for: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var request = request
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 65536)
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: 65536)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            buffer.deallocate()
            stream.close()
            request.httpBody = data
        }
        do {
            let (status, body) = try FakeRelay.relay(for: request)!.handle(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
