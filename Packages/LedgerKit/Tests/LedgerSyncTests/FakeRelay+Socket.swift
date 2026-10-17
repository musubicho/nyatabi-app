import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync

final class FakeSocket: SyncTransport, @unchecked Sendable {
    let messages: AsyncThrowingStream<SyncInbound, Error>
    private let continuation: AsyncThrowingStream<SyncInbound, Error>.Continuation
    private let relay: FakeRelay
    private let client: RelayClient
    var device: String?
    var subscribed = false
    var following: Set<String> = []
    var delivered: [String: Int] = [:]

    init(relay: FakeRelay, client: RelayClient) {
        self.relay = relay
        self.client = client
        (messages, continuation) = AsyncThrowingStream.makeStream()
    }

    func connect() async throws {
        let used = try await client.token()
        try relay.withState { relay in
            if relay.offline { throw RelayError.offline }
            if relay.upgradeRequired { throw client.requireUpgrade() }
            if let code = relay.transportError { throw RelayError.network(code.rawValue) }
            guard let device = relay.devices[used] else {
                client.resetToken(ifStill: used)
                throw RelayError.unauthorized
            }
            self.device = device
            if !relay.sockets.contains(where: { $0 === self }) { relay.sockets.append(self) }
        }
    }

    func send(_ message: SyncOutbound) async throws {
        let frame = try JSONSerialization.jsonObject(with: Data(try message.encoded().utf8)) as! [String: Any]
        try relay.withState { relay in
            guard device != nil, relay.sockets.contains(where: { $0 === self }) else { throw RelayError.offline }
            relay.receive(frame, from: self)
        }
    }

    func close() {
        relay.withState { relay in relay.sockets.removeAll { $0 === self } }
        continuation.finish()
    }

    func deliver(_ type: String, _ fields: [String: Any] = [:]) {
        delivered[type, default: 0] += 1
        do {
            let data = try JSONSerialization.data(withJSONObject: fields.merging(["type": type]) { $1 })
            if let message = try SyncInbound.decode(String(decoding: data, as: UTF8.self)) { continuation.yield(message) }
        } catch {
            continuation.finish(throwing: error)
        }
    }

    func fail(_ error: Error) { continuation.finish(throwing: error) }
}

extension FakeRelay {
    func transport(for client: RelayClient) -> FakeSocket { FakeSocket(relay: self, client: client) }

    static var agentMessage: [String: Any] {
        ["role": "assistant", "content": [["type": "text", "text": "ok"]], "api": "openai-completions", "provider": "openai", "model": "fixture",
         "stopReason": "stop", "timestamp": 1,
         "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0, "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]]
    }
    static var agentStart: (String, [String: Any]) { ("agent.event", ["event": ["type": "start", "partial": agentMessage.merging(["content": [Any]()]) { $1 }]]) }
    static var agentDone: (String, [String: Any]) { ("agent.event", ["event": ["type": "done", "reason": "stop", "message": agentMessage]]) }
    static func agentReply(_ frame: [String: Any]) -> [(String, [String: Any])] { [agentStart, agentDone] }
    static func agentError(_ status: Int, _ body: [String: Any]) -> ([String: Any]) -> [(String, [String: Any])] {
        { _ in [("agent.error", ["status": status, "body": body])] }
    }

    func scriptAgent(_ scripts: ([String: Any]) -> [(String, [String: Any])]...) { withState { $0.agentScripts.append(contentsOf: scripts) } }

    var sentAgentFrames: [[String: Any]] { withState { $0.agentFrames } }

    func deliverToSockets(_ type: String, _ fields: [String: Any]) { withState { relay in relay.sockets.forEach { $0.deliver(type, fields) } } }

    func dropSockets(with error: Error = RelayError.network(URLError.networkConnectionLost.rawValue)) {
        withState { relay in
            let dropped = relay.sockets
            relay.sockets.removeAll()
            dropped.forEach { $0.fail(error) }
        }
    }

    func injectSocketError(code: String, retryAfter: Int? = nil) {
        withState { relay in
            relay.sockets.forEach { $0.deliver("error", ["code": code].merging(retryAfter.map { ["retryAfter": $0] } ?? [:]) { $1 }) }
        }
    }

    func receive(_ frame: [String: Any], from socket: FakeSocket) {
        let type = frame["type"] as! String
        clientMessages[type, default: 0] += 1
        if rateLimitedMessages > 0, !type.hasPrefix("agent.") {
            rateLimitedMessages -= 1
            let msgId = anonymousRateLimits ? nil : frame["msgId"] as? String
            socket.deliver("error", ["code": "RATE_LIMITED", "retryAfter": 1].merging(msgId.map { ["msgId": $0] } ?? [:]) { $1 })
            return
        }
        switch type {
        case "hello":
            helloFrames.append(frame)
            hello(frame, from: socket)
        case let group where group.hasPrefix("group."):
            groupFrames.append(frame)
            if group == "group.send" { groupSend(frame, from: socket) }
        case "presence": break
        case "push" where badMessagePushes > 0 && !(frame["actions"] as? [Any] ?? []).isEmpty:
            badMessagePushes -= 1
            socket.deliver("error", ["code": "BAD_MESSAGE"])
        case "push": push(frame, from: socket)
        case "register" where silentRegisters: break
        case "register": register(frame, from: socket)
        case "fetch":
            let ledger = (frame["ledgerId"] as! String).lowercased()
            guard isMember(socket.device!, ledger) else { return sendMembershipState(ledger, to: socket) }
            sendActions(ledger, after: (frame["after"] as! NSNumber).int64Value, limit: (frame["limit"] as? NSNumber)?.intValue, to: socket, drain: false)
        case "chat.fetch":
            if liveChatBeforeFetchReply, var live = chatEvents.last {
                liveChatBeforeFetchReply = false
                live.seq += 1
                live.event["seq"] = live.seq
                live.event["turnId"] = EntityID().description
                chatEvents.append(live)
                socket.deliver("chat", ["events": [live.event.filter { $0.key != "toDevice" }], "hasMore": false])
            }
            sendChat(after: (frame["after"] as! NSNumber).int64Value, to: socket, drain: false)
        case "agent.model":
            agentFrames.append(frame)
            let streamId = frame["streamId"] as! String
            let script = agentScripts.isEmpty ? Self.agentReply : agentScripts.removeFirst()
            for (type, fields) in script(frame) { socket.deliver(type, fields.merging(["streamId": streamId]) { $1 }) }
        case "agent.cancel":
            agentCancels.append(frame["streamId"] as! String)
        case "chat.ack":
            chatCursors[socket.device!] = max(chatCursors[socket.device!] ?? 0, (frame["seq"] as! NSNumber).int64Value)
        default:
            socket.deliver("error", ["code": "BAD_MESSAGE"])
        }
    }

    func fanOut(_ ledger: String, _ rows: [StoredAction], prevSeq: Int64, except device: String) {
        let current = rows.filter { row in log[ledger, default: []].contains { $0.id == row.id && $0.seq == row.seq } }
        guard !rows.isEmpty else { return }
        var frames: [[String: Any]] = []
        var previous = prevSeq
        for start in stride(from: 0, to: current.count, by: socketPageSize) {
            let chunk = Array(current[start..<min(start + socketPageSize, current.count)])
            frames.append(["ledgerId": ledger, "prevSeq": previous, "through": chunk.last!.seq, "actions": actionItems(chunk), "hasMore": false])
            previous = chunk.last!.seq
        }
        if previous < lastSeq(ledger) { frames.append(["ledgerId": ledger, "prevSeq": previous, "through": lastSeq(ledger), "actions": [], "hasMore": false]) }
        for socket in sockets where socket.subscribed && socket.device != device && isMember(socket.device!, ledger) {
            for frame in frames { socket.deliver("actions", frame) }
        }
    }

    func fanOutChat(user: String, event: [String: Any], except device: String) {
        guard !suppressChatFanOut else { return }
        let target = event["toDevice"] as? String
        for socket in sockets where socket.subscribed && socket.device != device && owners[socket.device!] == user && target.map({ $0 == socket.device }) != false {
            socket.deliver("chat", ["events": [event.filter { $0.key != "toDevice" }], "hasMore": false])
        }
    }

    func fanOutTransfer(id: String, user: String, from device: String) {
        for socket in sockets where socket.subscribed && socket.device != device && owners[socket.device!] == user {
            socket.deliver("transfer", ["id": id, "deviceId": device])
        }
    }

    func notifyRemoved(_ ledger: String, principal removed: String) {
        for socket in sockets where socket.subscribed && principal(socket.device!) == removed {
            socket.deliver("ledger", ["ledgerId": ledger, "state": "removed"])
        }
    }

    private func hello(_ frame: [String: Any], from socket: FakeSocket) {
        socket.subscribed = true
        let device = socket.device!
        var mentioned: Set<String> = []
        for item in frame["ledgers"] as? [[String: Any]] ?? [] {
            let ledger = (item["id"] as! String).lowercased()
            let cursor = (item["cursor"] as! NSNumber).int64Value
            mentioned.insert(ledger)
            guard isMember(device, ledger) else { sendMembershipState(ledger, to: socket); continue }
            if item["generation"] as? String != generations[ledger] || cursor > lastSeq(ledger) {
                socket.deliver("ledger", ["ledgerId": ledger, "state": "reset", "generation": generations[ledger]!, "shared": shared.contains(ledger), "role": role(device, ledger)])
                sendActions(ledger, after: 0, limit: nil, to: socket, drain: true)
            } else {
                sendActions(ledger, after: cursor, limit: nil, to: socket, drain: true)
            }
        }
        for ledger in members.keys.sorted() where isMember(device, ledger) && !mentioned.contains(ledger) {
            socket.deliver("ledger", ["ledgerId": ledger, "state": "registered", "generation": generations[ledger]!, "shared": shared.contains(ledger), "role": role(device, ledger)])
            sendActions(ledger, after: 0, limit: nil, to: socket, drain: true)
        }
        socket.following = Set(members.keys.filter { isMember(device, $0) })
        sendChat(after: (frame["chatCursor"] as? NSNumber)?.int64Value ?? 0, to: socket, drain: true)
        let user = owners[device]
        for (id, transfer) in chatTransfers where transfer.user == user && transfer.to != device && transfer.claimedBy == nil {
            socket.deliver("transfer", ["id": id, "deviceId": transfer.to])
        }
        socket.deliver("roles", ["ledgers": members.keys.sorted().filter { isMember(device, $0) }.map { ["ledgerId": $0, "role": role(device, $0)] }])
        socket.deliver("ready")
    }

    private func push(_ frame: [String: Any], from socket: FakeSocket) {
        let device = socket.device!
        if failPushes { return socket.deliver("error", ["code": "INTERNAL_ERROR", "msgId": frame["msgId"] as! String]) }
        let restoring = frame["restore"] as? Bool == true
        var accepted: [[String: Any]] = []
        var rejected: [[String: Any]] = []
        var inserted: [String: [StoredAction]] = [:]
        var prevSeqs: [String: Int64] = [:]
        for item in frame["actions"] as? [[String: Any]] ?? [] {
            let id = item["id"] as! String
            let ledger = (item["ledgerId"] as! String).lowercased()
            guard isMember(device, ledger) else {
                rejected.append(["id": id, "code": members[ledger]?[principal(device)] == false ? "MEMBERSHIP_REMOVED" : "NOT_MEMBER"])
                continue
            }
            if (!restoring && HLC(id)?.deviceId.description != device) || rejectedIds.contains(id) {
                rejected.append(["id": id, "code": "VALIDATION_FAILED"])
                continue
            }
            let entity = item["entity"] as! String
            if let winner = log[ledger]?.first(where: { $0.entityId == (item["entityId"] as! String).lowercased() }), winner.id > id {
                accepted.append(["id": id, "seq": winner.seq])
                continue
            }
            if entity == "ledger", role(device, ledger) != "owner" {
                rejected.append(["id": id, "code": "NOT_OWNER"])
                continue
            }
            if entity != "ledger", completed.contains(ledger) {
                rejected.append(["id": id, "code": "LEDGER_COMPLETED"])
                continue
            }
            if prevSeqs[ledger] == nil { prevSeqs[ledger] = lastSeq(ledger) }
            let payload = String(decoding: try! JSONSerialization.data(withJSONObject: item["payload"]!, options: [.sortedKeys]), as: UTF8.self)
            let stored = store(ledger, id: id, entity: item["entity"] as! String, entityId: (item["entityId"] as! String).lowercased(),
                               payload: payload, actorId: restoring ? HLC(id)!.deviceId.description : device)
            if stored.conflict {
                rejected.append(["id": id, "code": "ACTION_ID_CONFLICT"])
                continue
            }
            if let row = stored.written { inserted[ledger, default: []].append(row) }
            accepted.append(["id": id, "seq": stored.seq])
        }
        let ranges: [[String: Any]] = inserted.keys.sorted().map { ["ledgerId": $0, "prevSeq": prevSeqs[$0]!, "through": lastSeq($0)] }
        if dropBeforeAck, !(frame["actions"] as? [Any] ?? []).isEmpty {
            dropBeforeAck = false
            sockets.removeAll { $0 === socket }
            socket.fail(RelayError.network(URLError.networkConnectionLost.rawValue))
        } else {
            socket.deliver("ack", ["msgId": frame["msgId"] as! String, "accepted": accepted, "rejected": rejected, "ledgers": ranges])
        }
        for (ledger, rows) in inserted { fanOut(ledger, rows, prevSeq: prevSeqs[ledger]!, except: device) }
    }

    private func register(_ frame: [String: Any], from socket: FakeSocket) {
        let device = socket.device!
        let ledger = (frame["ledgerId"] as! String).lowercased()
        let markShared = frame["shared"] as? Bool == true
        if members[ledger] == nil {
            guard markShared || owners[device].map(cloudSync.contains) == true else {
                return socket.deliver("ledger", ["ledgerId": ledger, "state": "cloudSyncOff"])
            }
            if markShared { shared.insert(ledger) }
            members[ledger] = [principal(device): true]
            ledgerOwners[ledger] = principal(device)
            generations[ledger] = UUID().uuidString
            return announce(ledger, to: principal(device))
        } else if isMember(device, ledger) {
            if markShared { shared.insert(ledger) }
        } else {
            return sendMembershipState(ledger, to: socket)
        }
        socket.deliver("ledger", ["ledgerId": ledger, "state": "registered", "generation": generations[ledger]!, "shared": shared.contains(ledger), "role": role(device, ledger)])
        if socket.following.insert(ledger).inserted { sendActions(ledger, after: 0, limit: nil, to: socket, drain: true) }
    }

    func announce(_ ledger: String, to principal: String) {
        for socket in sockets where self.principal(socket.device!) == principal && isMember(socket.device!, ledger) {
            socket.following.insert(ledger)
            socket.deliver("ledger", ["ledgerId": ledger, "state": "registered", "generation": generations[ledger]!, "shared": shared.contains(ledger), "role": role(socket.device!, ledger)])
            sendActions(ledger, after: 0, limit: nil, to: socket, drain: true)
        }
    }

    private func sendMembershipState(_ ledger: String, to socket: FakeSocket) {
        let removed = members[ledger]?[principal(socket.device!)] == false
        socket.deliver("ledger", ["ledgerId": ledger, "state": removed ? "removed" : "unknown"])
    }

    private func sendActions(_ ledger: String, after: Int64, limit: Int?, to socket: FakeSocket, drain: Bool) {
        let size = min(limit ?? socketPageSize, socketPageSize)
        var cursor = after
        while true {
            let rows = log[ledger, default: []].filter { $0.seq > cursor }
            if rows.isEmpty {
                if !drain { socket.deliver("actions", ["ledgerId": ledger, "prevSeq": cursor, "through": max(cursor, lastSeq(ledger)), "actions": [], "hasMore": false]) }
                return
            }
            let page = Array(rows.prefix(size))
            let more = rows.count > size
            let through = more ? page.last!.seq : lastSeq(ledger)
            socket.deliver("actions", ["ledgerId": ledger, "prevSeq": cursor, "through": through, "actions": actionItems(page), "hasMore": more])
            cursor = through
            if !more || !drain { return }
        }
    }

    private func sendChat(after: Int64, to socket: FakeSocket, drain: Bool) {
        let device = socket.device!
        guard let user = owners[device] else { return }
        var cursor = after
        while true {
            let visible = chatEvents.filter { $0.user == user && $0.seq > cursor && ($0.event["toDevice"] as? String).map { $0 == device } != false }
            guard !visible.isEmpty else {
                if !drain { socket.deliver("chat", ["events": [], "hasMore": false]) }
                return
            }
            let page = Array(visible.prefix(chatPageSize))
            let more = visible.count > chatPageSize
            socket.deliver("chat", ["events": page.map { $0.event.filter { $0.key != "toDevice" } }, "hasMore": more])
            cursor = page.last!.seq
            if !more || !drain { return }
        }
    }

    private func actionItems(_ rows: [StoredAction]) -> [[String: Any]] {
        rows.map { row in
            ["id": row.id, "entity": row.entity, "entityId": row.entityId, "actorId": row.actorId, "seq": row.seq,
             "payload": try! JSONSerialization.jsonObject(with: Data(row.payload.utf8))]
        }
    }
}
