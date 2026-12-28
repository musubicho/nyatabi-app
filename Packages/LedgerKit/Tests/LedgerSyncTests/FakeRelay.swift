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

    let lock = NSLock()
    let host = "relay-\(EntityID().description.lowercased()).test"
    var baseURL: URL { URL(string: "http://\(host)")! }
    var devices: [String: String] = [:]
    var members: [String: [String: Bool]] = [:]
    var log: [String: [StoredAction]] = [:]
    var lastSeqs: [String: Int64] = [:]
    var generations: [String: String] = [:]
    private var invites: [String: String] = [:]
    private var sessions: [String: String] = [:]
    var owners: [String: String] = [:]
    var cloudSync: Set<String> = []
    var groupAgent: [String: (suggestions: Bool?, cloudAI: Bool)] = [:]
    var weatherOff: Set<String> = []
    var notices: [WeatherNotice] = []
    var aiPool: [String: Any] = ["mine": ["enabled": false, "monthlyCapPoints": 0], "contributors": [], "usage": [], "month": "2026-12"]
    var aiPoolPuts: [String] = []
    var extraNoticeRows: [[String: Any]] = []
    var shared: Set<String> = []
    var subscriptions: [String: String] = [:]
    var sandboxPurchaseSkipped = false
    var offline = false
    var upgradeRequired = false
    var minimumAppVersion: String?
    var appVersions: [String?] = []
    var transportError: URLError.Code?
    var forcedRefusal: (status: Int, code: String)?
    var rejectedIds: Set<String> = []
    var ledgerOwners: [String: String] = [:]
    var completed: Set<String> = []
    var forcedPushStatus: Int?
    var failPushes = false
    var dropBeforeAck = false
    var requests: [String] = []
    var cookie: String?
    var agentMessages: [[String: Any]] = []
    var agentActiveRunId: String?
    var cloudImages: [String: Data] = [:]
    var cardActions: [String] = []
    var feedback: [[String: Any]] = []
    var feedbackLimitReached = false
    var importReply: (_ conversation: [String: Any]) -> (Int, String?) = { _ in (200, nil) }
    private var agentConversations: [String: [String: Any]] = [:]
    var chatEvents: [(user: String, seq: Int64, event: [String: Any])] = []
    var chatCursors: [String: Int64] = [:]
    var chatHolds: [String: (device: String, turn: String)] = [:]
    var chatBlobs: [String: (mimeType: String, data: Data)] = [:]
    var failingBlobs: Set<String> = []
    var chatTransfers: [String: (user: String, to: String, claimedBy: String?)] = [:]
    var refuseChatPublish = false
    var locateReply: (status: Int, code: String, sent: Bool) = (200, "", true)
    var refreshWoken = 0
    var clientMessages: [String: Int] = [:]
    var sockets: [FakeSocket] = []
    var socketPageSize = 500
    var chatPageSize = 100
    var suppressChatFanOut = false
    var liveChatBeforeFetchReply = false
    var rateLimitedMessages = 0
    var anonymousRateLimits = false
    var silentRegisters = false
    var badMessagePushes = 0
    var sharedLocations: [[String: Any]] = []
    var agentFrames: [[String: Any]] = []
    var agentCancels: [String] = []
    var agentScripts: [([String: Any]) -> [(String, [String: Any])]] = []
    var helloFrames: [[String: Any]] = []
    var groupFrames: [[String: Any]] = []
    var groupRows: [String: [[String: Any]]] = [:]
    var refuseGroupSends: String?
    var refuseGroupImages: (status: Int, code: String)?
    var groupImageUploads: [String] = []
    var groupPhotoBytes: [String: Data] = [:]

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

    func withState<T>(_ body: (FakeRelay) throws -> T) rethrows -> T { try lock.withLock { try body(self) } }

    func revokeAllTokens() { withState { $0.devices.removeAll() } }

    func eraseServer() {
        withState {
            $0.devices.removeAll(); $0.members.removeAll(); $0.log.removeAll(); $0.generations.removeAll()
            $0.invites.removeAll(); $0.sessions.removeAll(); $0.owners.removeAll(); $0.shared.removeAll()
        }
    }

    func eraseReplica(_ ledger: EntityID) {
        withState { $0.members[ledger.description] = nil; $0.log[ledger.description] = nil; $0.lastSeqs[ledger.description] = nil; $0.generations[ledger.description] = nil }
    }

    func remove(device: EntityID, from ledger: EntityID) {
        withState {
            let id = ledger.description.lowercased(), device = device.description.lowercased()
            $0.members[id]?[device] = false
            $0.notifyRemoved(id, principal: device)
        }
    }

    func handle(_ request: URLRequest) throws -> (Int, Data, [String: String]) {
        try lock.withLock {
            requests.append("\(request.httpMethod ?? "GET") \(request.url!.path)")
            appVersions.append(request.value(forHTTPHeaderField: "X-Nyatabi-Version"))
            if offline { throw URLError(.notConnectedToInternet) }
            if upgradeRequired {
                let response = error(426, "CLIENT_UPGRADE_REQUIRED")
                return (response.0, response.1, ["X-Nyatabi-Min-Version": minimumAppVersion ?? "999.0.0"])
            }
            if let transportError { throw URLError(transportError) }
            let parts = request.url!.path.split(separator: "/").map(String.init)
            if let forcedRefusal, parts != ["api", "client"] { return error(forcedRefusal.status, forcedRefusal.code) }
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let method = request.httpMethod ?? "GET"
            if method == "GET", parts == ["api", "client"] { return ok(200, minimumAppVersion.map { ["minimumVersion": $0] } ?? [:]) }
            if method == "POST", parts == ["api", "devices"] {
                let actor = (body["actorId"] as! String).lowercased()
                if devices.values.contains(actor) { return error(409, "DEVICE_EXISTS") }
                let token = EntityID().description
                devices[token] = actor
                return ok(201, ["token": token])
            }
            if parts.starts(with: ["api", "auth"]), method != "GET", request.value(forHTTPHeaderField: "Cookie") != nil {
                return error(403, "MISSING_OR_NULL_ORIGIN")
            }
            if parts.starts(with: ["api", "auth"]), method == "POST", request.value(forHTTPHeaderField: "Content-Type") != "application/json" {
                return error(415, "UNSUPPORTED_MEDIA_TYPE")
            }
            if method == "POST", parts == ["api", "auth", "sign-in", "social"] {
                guard body["provider"] as? String == "apple", let idToken = body["idToken"] as? [String: String],
                      let user = idToken["token"], idToken["nonce"] != nil else { return error(400, "BAD_REQUEST") }
                let session = "session-\(EntityID().description)"
                sessions[session] = user
                return (200, try JSONSerialization.data(withJSONObject: ["token": session, "user": ["id": user]]), ["set-auth-token": session, "Set-Cookie": "better-auth.session_token=\(session); Path=/; HttpOnly"])
            }
            let bearer = request.value(forHTTPHeaderField: "Authorization").flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil } ?? ""
            if let user = sessions[bearer] { return try handle(method, parts, body, session: bearer, user: user) }
            guard let device = devices[bearer] else { return error(401, "UNAUTHORIZED") }
            switch (method, parts) {
            case ("GET", ["api", "account"]):
                return owners[device].map { ok(200, account($0)) } ?? error(404, "NOT_FOUND")
            case ("POST", ["api", "account", "sign-out"]):
                // As the relay does: ledgers the device reached only through the account are removed for it.
                let reachable = members.keys.filter { isMember(device, $0) }
                owners[device] = nil
                for ledger in reachable where !isMember(device, ledger) { notifyRemoved(ledger, principal: device) }
                return (204, Data(), [:])
            case ("PUT", ["api", "account", "cloud-sync"]):
                guard let user = owners[device] else { return error(404, "NOT_FOUND") }
                let enabled = body["enabled"] as! Bool
                var deleted: [String] = []
                if enabled { cloudSync.insert(user) } else {
                    cloudSync.remove(user)
                    deleted = members.keys.filter { ledger in
                        !shared.contains(ledger) && members[ledger]?.filter(\.value).keys.sorted() == ["user:\(user)"]
                    }.sorted()
                    for ledger in deleted { members[ledger] = nil; log[ledger] = nil; lastSeqs[ledger] = nil }
                }
                return ok(200, ["cloudSync": enabled, "deletedLedgerIds": deleted])
            case ("PUT", ["api", "account", "group-agent"]):
                guard let user = owners[device] else { return error(404, "NOT_FOUND") }
                guard let cloudAI = body["cloudAI"] as? Bool, body.keys.contains("suggestions") else { return error(422, "VALIDATION_FAILED") }
                groupAgent[user] = (body["suggestions"] as? Bool, cloudAI)
                return ok(200, ["groupSuggestions": body["suggestions"]!, "cloudAI": cloudAI])
            case ("PUT", ["api", "account", "weather-reminders"]):
                guard let user = owners[device], let enabled = body["enabled"] as? Bool else { return error(422, "VALIDATION_FAILED") }
                if enabled { weatherOff.remove(user) } else { weatherOff.insert(user) }
                return ok(200, ["weatherReminders": enabled])
            case ("GET", ["api", "proactive", "notices"]):
                let rows = try notices.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) }
                return ok(200, ["notices": rows + extraNoticeRows])
            default: break
            }
            if method == "POST", parts.count == 5, parts[1] == "proactive", parts[4] == "resolve",
               let index = notices.firstIndex(where: { $0.id == parts[3] }), let resolution = body["resolution"] as? String {
                let won = notices[index].resolution == nil
                if won { notices[index].resolution = resolution }
                return ok(200, ["id": parts[3], "resolution": notices[index].resolution!, "won": won])
            }
            if parts.count >= 3, parts[1] == "chat" { return try handleChat(method, parts, body, request, device: device) }
            if method == "POST", parts.count == 4, parts[1] == "invites", parts[3] == "redeem" {
                guard let ledger = invites[parts[2]] else { return error(410, "INVITE_GONE") }
                let joined = members[ledger]?[principal(device)] != true
                members[ledger, default: [:]][principal(device)] = true
                if joined { announce(ledger, to: principal(device)) }
                return ok(200, ["ledgerId": ledger])
            }
            if method == "POST", parts == ["api", "group", "images", "missing"] {
                let held = Set(groupImageUploads.map { String($0.prefix { $0 != "?" }) })
                return ok(200, ["missing": (body["hashes"] as! [String]).filter { !held.contains($0) }])
            }
            if method == "PUT", parts.count == 5, parts[1] == "group", parts[2] == "images" {
                if let refusal = refuseGroupImages { return error(refusal.status, refusal.code) }
                guard !request.url!.absoluteString.contains("%3F") else { return error(404, "NOT_FOUND") }
                groupImageUploads.append(parts[4] + (request.url?.query.map { "?\($0)" } ?? ""))
                groupPhotoBytes["\(parts[3])/\(parts[4])"] = request.httpBody
                return (204, Data(), [:])
            }
            if method == "GET", parts.count == 5, parts[1] == "group", parts[2] == "images" {
                guard let data = groupPhotoBytes["\(parts[3])/\(parts[4])"] else { return error(404, "NOT_FOUND") }
                return (200, data, ["content-type": "image/jpeg"])
            }
            guard parts.count >= 3, parts[1] == "ledgers" else { return error(404, "NOT_FOUND") }
            let ledger = parts[2].lowercased()
            if method == "PUT", parts.count == 3 {
                let markShared = request.url!.query == "shared=true"
                if members[ledger] == nil {
                    guard markShared || owners[device].map(cloudSync.contains) == true else { return error(403, "CLOUD_SYNC_OFF") }
                    if markShared { shared.insert(ledger) }
                    members[ledger] = [principal(device): true]
                    ledgerOwners[ledger] = principal(device)
                    generations[ledger] = UUID().uuidString
                    announce(ledger, to: principal(device))
                    return ok(201, ["ledgerId": ledger, "generation": generations[ledger]!, "shared": shared.contains(ledger)])
                }
                if markShared, isMember(device, ledger) { shared.insert(ledger) }
                return isMember(device, ledger) ? ok(200, ["ledgerId": ledger, "generation": generations[ledger]!, "shared": shared.contains(ledger)]) : error(403, members[ledger]?[principal(device)] == false ? "MEMBERSHIP_REMOVED" : "NOT_MEMBER")
            }
            guard isMember(device, ledger) else { return error(403, members[ledger]?[principal(device)] == false ? "MEMBERSHIP_REMOVED" : "NOT_MEMBER") }
            switch (method, parts.count > 3 ? parts[3] : "") {
            case ("POST", "actions"):
                if let forcedPushStatus { return error(forcedPushStatus, "FORCED") }
                let batch = body["actions"] as! [[String: Any]]
                let restoring = parts.last == "restore"
                if !restoring, batch.contains(where: { HLC($0["id"] as! String)?.deviceId.description != device }) { return error(422, "VALIDATION_FAILED") }
                if batch.contains(where: { rejectedIds.contains($0["id"] as! String) }) { return error(422, "VALIDATION_FAILED") }
                var accepted: [[String: Any]] = []
                var inserted: [StoredAction] = []
                let prevSeq = lastSeq(ledger)
                for item in batch {
                    let id = item["id"] as! String
                    let payload = String(decoding: try JSONSerialization.data(withJSONObject: item["payload"]!, options: [.sortedKeys]), as: UTF8.self)
                    let stored = store(ledger, id: id, entity: item["entity"] as! String, entityId: (item["entityId"] as! String).lowercased(),
                                       payload: payload, actorId: restoring ? HLC(id)!.deviceId.description : device)
                    accepted.append(["id": id, "seq": stored.seq])
                    if let row = stored.written { inserted.append(row) }
                }
                fanOut(ledger, inserted, prevSeq: prevSeq, except: device)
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
                return ok(200, ["actions": page, "lastSeq": lastSeq(ledger), "hasMore": rows.count > limit])
            case ("POST", "invites"):
                let token = "invite-\(EntityID().description)"
                invites[token] = ledger
                return ok(201, ["token": token, "expiresAt": "2026-10-05T00:00:00.000Z"])
            case ("DELETE", "invites"):
                invites = invites.filter { $0.value != ledger }
                return (204, Data(), [:])
            case ("GET", "members"):
                let list = (members[ledger] ?? [:]).filter(\.value).keys.flatMap(devices(of:)).sorted().map { ["deviceId": $0, "joinedAt": "2026-09-28T00:00:00.000Z"] }
                return ok(200, list)
            case ("POST", "locate"):
                return locateReply.status == 200 ? ok(200, ["sent": locateReply.sent]) : error(locateReply.status, locateReply.code)
            case ("POST", "locations") where parts.last == "refresh":
                return ok(200, ["woken": refreshWoken])
            case ("POST", "location"):
                sharedLocations.append(body)
                return (204, Data(), [:])
            case ("DELETE", "members"):
                members[ledger]?[principal(parts[4].lowercased())] = false
                notifyRemoved(ledger, principal: principal(parts[4].lowercased()))
                return (204, Data(), [:])
            default:
                return error(404, "NOT_FOUND")
            }
        }
    }

    private func handle(_ method: String, _ parts: [String], _ body: [String: Any], session: String, user: String) throws -> (Int, Data, [String: String]) {
        switch (method, parts) {
        case ("POST", ["api", "account", "devices"]):
            guard let device = devices[body["deviceToken"] as? String ?? ""] else { return error(401, "UNAUTHORIZED") }
            if let owner = owners[device], owner != user { return error(409, "DEVICE_BOUND") }
            owners[device] = user
            for ledger in members.keys where members[ledger]?[device] == true {
                members[ledger]?[device] = false
                members[ledger]?["user:\(user)"] = true
            }
            return ok(200, account(user))
        case ("POST", ["api", "agent", "conversations"]):
            let key = "\(user)/\(body["scope"] ?? "")/\(body["ledgerId"] ?? "")"
            let conversation = agentConversations[key] ?? ["id": body["id"] ?? EntityID().description, "scope": body["scope"] ?? "home", "ledgerId": body["ledgerId"] ?? NSNull(),
                                                           "createdAt": 1_790_000_000_000, "updatedAt": 1_790_000_000_000]
            agentConversations[key] = conversation
            return ok(200, conversation)
        case ("GET", let path) where path.count == 5 && path[2] == "conversations" && path[4] == "messages":
            let cursor = agentMessages.compactMap { $0["updatedAt"] as? Double }.max()
            return ok(200, ["messages": agentMessages, "activeRunId": agentActiveRunId as Any? ?? NSNull(), "cursor": cursor as Any? ?? NSNull()])
        case ("GET", let path) where path.count == 4 && path[2] == "images":
            guard let data = cloudImages[path[3]] else { return error(404, "NOT_FOUND") }
            return (200, data, ["Content-Type": "image/jpeg"])
        case ("DELETE", ["api", "agent", "images"]):
            let ids = (body["ids"] as? [String] ?? []).filter { cloudImages[$0] != nil }
            for id in ids { cloudImages[id] = nil }
            return ok(200, ["deleted": ids])
        case ("POST", ["api", "feedback"]):
            if feedbackLimitReached { return error(429, "FEEDBACK_LIMIT_REACHED") }
            let sent = feedback.contains { $0["clientId"] as? String == body["clientId"] as? String }
            if !sent { feedback.append(body.merging(["user": user]) { first, _ in first }) }
            return ok(200, ["id": "00000000-0000-4000-8000-\(String(format: "%012d", feedback.count))", "created": !sent])
        case ("POST", ["api", "agent", "import"]):
            let conversations = body["conversations"] as? [[String: Any]] ?? []
            var imported: [String] = []
            var skipped: [[String: Any]] = []
            for conversation in conversations {
                let id = (conversation["conversation"] as? [String: Any])?["id"] as? String ?? ""
                let (status, reason) = importReply(conversation)
                if status != 200 { return error(status, "REJECTED") }
                if let reason { skipped.append(["conversationId": id, "reason": reason]) } else { imported.append(id) }
            }
            return ok(200, ["imported": imported, "skipped": skipped])
        case ("POST", let path) where path.count == 5 && path[2] == "cards":
            cardActions.append("\(path[4]) \(path[3]) \(body["expenseId"] ?? "-")")
            return ok(200, ["state": path[4] == "accept" ? "accepted" : "dismissed"])
        case ("GET", let path) where path.count == 4 && path[1] == "ledgers" && path[3] == "ai-pool":
            return ok(200, aiPool)
        case ("PUT", let path) where path.count == 4 && path[1] == "ledgers" && path[3] == "ai-pool":
            guard let enabled = body["enabled"] as? Bool, let cap = body["monthlyCapPoints"] as? Int else { return error(422, "VALIDATION_FAILED") }
            aiPoolPuts.append("\(path[2]) \(enabled) \(cap)")
            aiPool["mine"] = ["enabled": enabled, "monthlyCapPoints": cap]
            return ok(200, aiPool)
        case ("GET", ["api", "billing", "status"]):
            return ok(200, billingStatus(user))
        case ("POST", ["api", "billing", "transactions"]):
            guard let jws = body["signedTransaction"] as? String, jws.hasPrefix("jws.") else { return error(400, "INVALID_TRANSACTION") }
            if let owner = subscriptions[jws], owner != user { return error(409, "SUBSCRIPTION_OWNED") }
            if !sandboxPurchaseSkipped { subscriptions[jws] = user }
            return ok(200, ["status": billingStatus(user), "sandboxPurchaseSkipped": sandboxPurchaseSkipped])
        case ("POST", ["api", "nearby", "search"]):
            return ok(200, ["status": "ok", "echo": body])
        case ("POST", ["api", "auth", "sign-out"]):
            sessions[session] = nil
            return (200, try JSONSerialization.data(withJSONObject: ["success": true]), [:])
        case ("DELETE", ["api", "account"]):
            guard body["authorizationCode"] is String else { return error(400, "BAD_REQUEST") }
            let held = members.keys.filter { members[$0]?["user:\(user)"] == true }
            for ledger in held { members[ledger]?["user:\(user)"] = false }
            let solo = held.filter { members[$0]?.values.contains(true) != true }.sorted()
            for ledger in solo { members[ledger] = nil; log[ledger] = nil; lastSeqs[ledger] = nil }
            owners = owners.filter { $0.value != user }
            sessions = sessions.filter { $0.value != user }
            return ok(200, ["soloLedgerIds": solo])
        default:
            return error(404, "NOT_FOUND")
        }
    }

    private func billingStatus(_ user: String) -> [String: Any] {
        let pro = subscriptions.values.contains(user)
        let allowance: Any = pro ? ["limit": 1500, "used": 40, "remaining": 1460, "resetsAt": 1_792_000_000_000] : NSNull()
        return ["plan": pro ? "pro" : "free", "subscribed": pro, "lifetime": false, "resetsAt": pro ? 1_792_000_000_000 : NSNull(),
                "proExpiresAt": pro ? 1_792_000_000_000 : NSNull(),
                "points": ["available": pro ? 1560 : 100, "allowance": allowance, "gifted": 100, "purchased": 0],
                "appAccountToken": "7a1f3c2e-0000-4000-8000-\(String(user.utf8.reduce(0) { $0 &+ Int($1) }, radix: 16).padding(toLength: 12, withPad: "0", startingAt: 0))"]
    }

    func bind(_ actor: EntityID, to user: String) { withState { $0.owners[actor.description] = user } }

    private func handleChat(_ method: String, _ parts: [String], _ body: [String: Any], _ request: URLRequest, device: String) throws -> (Int, Data, [String: String]) {
        guard let user = owners[device] else { return error(403, "DEVICE_UNBOUND") }
        switch (method, Array(parts.dropFirst(2))) {
        case ("POST", ["claims"]):
            let key = "\(user)/\(body["conversation"] as! String)"
            if let hold = chatHolds[key], hold.device != device { return error(409, "CHAT_BUSY") }
            let cursor = chatCursors[device] ?? 0
            if chatEvents.contains(where: { $0.user == user && $0.seq > cursor && $0.event["conversation"] as? String == body["conversation"] as? String && $0.event["deviceId"] as? String != device }) {
                return error(409, "CHAT_STALE")
            }
            chatHolds[key] = (device, body["turnId"] as! String)
            return (204, Data(), [:])
        case ("POST", ["events"]):
            if refuseChatPublish { return error(413, "PAYLOAD_TOO_LARGE") }
            let seq = (chatEvents.filter { $0.user == user }.map(\.seq).max() ?? 0) + 1
            var event: [String: Any] = ["seq": seq, "conversation": body["conversation"]!, "turnId": body["turnId"]!, "deviceId": device, "payload": body["payload"]!]
            if let to = body["toDevice"] as? String { event["toDevice"] = to }
            chatEvents.append((user, seq, event))
            fanOutChat(user: user, event: event, except: device)
            let key = "\(user)/\(body["conversation"] as! String)"
            if chatHolds[key]?.device == device, chatHolds[key]?.turn == body["turnId"] as? String { chatHolds[key] = nil }
            return ok(200, ["seq": seq])
        case ("POST", ["transfers"]):
            let id = UUID().uuidString.lowercased()
            chatTransfers[id] = (user, device, nil)
            fanOutTransfer(id: id, user: user, from: device)
            return ok(200, ["id": id])
        case ("POST", let path) where path.count == 3 && path[0] == "transfers" && path[2] == "claim":
            guard let transfer = chatTransfers[path[1]], transfer.user == user else { return error(404, "NOT_FOUND") }
            if let claimed = transfer.claimedBy, claimed != device { return error(409, "CHAT_BUSY") }
            chatTransfers[path[1]]?.claimedBy = device
            return (204, Data(), [:])
        case ("POST", let path) where path.count == 3 && path[0] == "transfers" && path[2] == "finish":
            return (204, Data(), [:])
        case ("POST", ["blobs", "missing"]):
            return ok(200, ["missing": (body["sha256"] as! [String]).filter { chatBlobs["\(user)/\($0)"] == nil }])
        case ("PUT", let path) where path.count == 2 && path[0] == "blobs":
            if failingBlobs.contains(path[1]) { return error(500, "INTERNAL_ERROR") }
            chatBlobs["\(user)/\(path[1])"] = (request.value(forHTTPHeaderField: "Content-Type") ?? "", request.httpBody ?? Data())
            return (204, Data(), [:])
        case ("GET", let path) where path.count == 2 && path[0] == "blobs":
            guard let blob = chatBlobs["\(user)/\(path[1])"] else { return error(404, "NOT_FOUND") }
            return (200, blob.data, ["Content-Type": blob.mimeType])
        default:
            return error(404, "NOT_FOUND")
        }
    }

    func role(_ device: String, _ ledger: String) -> String { ledgerOwners[ledger] == principal(device) ? "owner" : "member" }

    func principal(_ device: String) -> String { owners[device].map { "user:\($0)" } ?? device }

    func isMember(_ device: String, _ ledger: String) -> Bool { members[ledger]?[principal(device)] == true }

    func devices(of principal: String) -> [String] {
        principal.hasPrefix("user:") ? owners.filter { "user:\($0.value)" == principal }.map(\.key) : [principal]
    }

    private func account(_ user: String) -> [String: Any] {
        ["userId": user, "deviceIds": owners.filter { $0.value == user }.map(\.key).sorted(),
         "ledgerIds": members.keys.filter { members[$0]?["user:\(user)"] == true }.sorted(), "cloudSync": cloudSync.contains(user),
         "groupSuggestions": groupAgent[user]?.suggestions as Any? ?? NSNull(), "cloudAI": groupAgent[user]?.cloudAI ?? false,
         "weatherReminders": !weatherOff.contains(user)]
    }

    private func ok(_ status: Int, _ data: Any) -> (Int, Data, [String: String]) {
        (status, try! JSONSerialization.data(withJSONObject: ["data": data]), [:])
    }

    private func error(_ status: Int, _ code: String) -> (Int, Data, [String: String]) {
        (status, try! JSONSerialization.data(withJSONObject: ["error": ["code": code, "message": code]]), [:])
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
            let relay = FakeRelay.relay(for: request)!
            // A custom URLProtocol bypasses URLSession's cookie handling, so emulate its default jar here.
            if request.httpShouldHandleCookies, let cookie = relay.withState({ $0.cookie }) { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
            let (status, body, headers) = try relay.handle(request)
            if request.httpShouldHandleCookies, let setCookie = headers["Set-Cookie"] {
                relay.withState { $0.cookie = String(setCookie.prefix { $0 != ";" }) }
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers.merging(["Content-Type": "application/json"]) { $1 })!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

extension FakeRelay {
    func lastSeq(_ ledger: String) -> Int64 { lastSeqs[ledger] ?? 0 }

    func store(_ ledger: String, id: String, entity: String, entityId: String, payload: String, actorId: String) -> (seq: Int64, written: StoredAction?, conflict: Bool) {
        var rows = log[ledger, default: []]
        if let index = rows.firstIndex(where: { $0.entityId == entityId }) {
            let row = rows[index]
            if row.id == id { return (row.seq, nil, row.payload != payload) }
            guard id > row.id else { return (row.seq, nil, false) }
            rows.remove(at: index)
        }
        let seq = lastSeq(ledger) + 1
        lastSeqs[ledger] = seq
        let row = StoredAction(id: id, ledgerId: ledger, entity: entity, entityId: entityId, payload: payload, actorId: actorId, seq: seq)
        rows.append(row)
        log[ledger] = rows
        return (seq, row, false)
    }
}
