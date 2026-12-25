import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private func object(_ text: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
}

private func action(_ actor: EntityID, ledger: EntityID, counter: Int = 0, payload: String = #"{"participant":[{"id":"X","name":"Ann"}]}"#) -> SyncAction {
    SyncAction(id: HLC(physicalMs: 1_700_000_000_000, counter: counter, deviceId: actor).id, ledgerId: ledger, entity: .participant,
               entityId: EntityID(), payload: payload, actorId: actor, serverSeq: nil)
}

private func collect(_ socket: FakeSocket, until stop: (SyncInbound) -> Bool) async throws -> [SyncInbound] {
    var seen: [SyncInbound] = []
    for try await message in socket.messages {
        seen.append(message)
        if stop(message) { break }
    }
    return seen
}

private func isReady(_ message: SyncInbound) -> Bool {
    if case .ready = message { true } else { false }
}

private func isAck(_ message: SyncInbound) -> Bool {
    if case .ack = message { true } else { false }
}

private struct Rig {
    let relay = FakeRelay()
    let ledger = EntityID()
    let a: RelayClient
    let b: RelayClient

    init() async throws {
        a = makeClient(relay)
        b = makeClient(relay, actorId: EntityID())
        _ = try await a.ensureLedger(ledger, shared: true)
        _ = try await b.token()
        let device = b.actorId.description
        relay.withState { $0.members[ledger.description.lowercased()]?[device] = true }
    }
}

@Test func encodesEveryClientMessageToTheProtocolShape() throws {
    let ledger = EntityID(), actor = EntityID()
    let hello = SyncOutbound.hello(ledgers: [SyncLedgerCursor(id: ledger, cursor: 7, generation: "g1"), SyncLedgerCursor(id: EntityID(), cursor: 0, generation: nil)], chatCursor: 3)
    let encoded = try object(hello.encoded())
    #expect(encoded["type"] as? String == "hello" && encoded["chatCursor"] as? Int == 3)
    let ledgers = try #require(encoded["ledgers"] as? [NSDictionary])
    #expect(ledgers[0] == ["id": ledger.description, "cursor": 7, "generation": "g1"] as NSDictionary)
    #expect(ledgers[1]["generation"] is NSNull)

    let item = action(actor, ledger: ledger, payload: #"{"participant":[{"latitude":26.123456789}]}"#)
    let push = try SyncOutbound.push(msgId: "m1", restore: true, actions: [item]).encoded()
    #expect(push.contains(#""latitude":26.123456789"#))
    #expect(try object(push) == ["type": "push", "msgId": "m1", "restore": true, "actions": [
        ["id": item.id, "ledgerId": ledger.description, "entity": "participant", "entityId": item.entityId.description, "payload": ["participant": [["latitude": 26.123456789]]]],
    ]] as NSDictionary)
    #expect(try object(SyncOutbound.push(msgId: "m2", restore: false, actions: []).encoded()) == ["type": "push", "msgId": "m2", "actions": []] as NSDictionary)

    #expect(try object(SyncOutbound.register(ledgerId: ledger, shared: true).encoded()) == ["type": "register", "ledgerId": ledger.description, "shared": true] as NSDictionary)
    #expect(try object(SyncOutbound.fetch(ledgerId: ledger, after: 5, limit: nil).encoded()) == ["type": "fetch", "ledgerId": ledger.description, "after": 5] as NSDictionary)
    #expect(try object(SyncOutbound.fetch(ledgerId: ledger, after: 5, limit: 100).encoded()) == ["type": "fetch", "ledgerId": ledger.description, "after": 5, "limit": 100] as NSDictionary)
    #expect(try object(SyncOutbound.chatFetch(after: 9).encoded()) == ["type": "chat.fetch", "after": 9] as NSDictionary)
    #expect(try object(SyncOutbound.chatAck(seq: 9).encoded()) == ["type": "chat.ack", "seq": 9] as NSDictionary)
}

@Test func decodesEveryServerMessageFromProtocolLiterals() throws {
    let ledger = EntityID(), device = EntityID(), turn = EntityID()
    guard case .ready? = try SyncInbound.decode(#"{"type":"ready"}"#), case .ping? = try SyncInbound.decode(#"{"type":"ping"}"#) else { Issue.record("ready/ping"); return }

    let actions = try SyncInbound.decode(#"{"type":"actions","ledgerId":"\#(ledger)","prevSeq":2,"through":7,"hasMore":true,"actions":[{"id":"a1","entity":"expense","entityId":"\#(device)","actorId":"\#(device)","payload":{"expense":[{"id":"E"}]},"seq":4},{"id":"a2","entity":"hologram","entityId":"\#(device)","actorId":"\#(device)","payload":{"hologram":[{"id":"H"}]},"seq":7}]}"#)
    guard case let .actions(frame)? = actions else { Issue.record("actions"); return }
    let items = frame.actions
    #expect(frame.ledgerId == ledger && frame.hasMore && frame.prevSeq == 2 && frame.through == 7)
    #expect(items.count == 1 && items[0].seq == 4 && items[0].entity == .expense && items[0].actorId == device)
    #expect(frame.unknown.map(\.entity) == ["hologram"] && frame.unknown.first?.serverSeq == 7)
    #expect(try object(items[0].payload) == ["expense": [["id": "E"]]] as NSDictionary)
    #expect(items[0].action(in: ledger).serverSeq == 4)

    let ack = try SyncInbound.decode(#"{"type":"ack","msgId":"m1","accepted":[{"id":"a1","seq":4}],"rejected":[{"id":"a2","code":"VALIDATION_FAILED"}],"ledgers":[{"ledgerId":"\#(ledger)","prevSeq":3,"through":4}]}"#)
    guard case let .ack(msgId, accepted, rejected, ranges)? = ack else { Issue.record("ack"); return }
    #expect(msgId == "m1" && accepted == [SyncAccepted(id: "a1", seq: 4)] && rejected == [SyncRejected(id: "a2", code: "VALIDATION_FAILED")])
    #expect(ranges == [SyncAckRange(ledgerId: ledger, prevSeq: 3, through: 4)])

    for state in ["registered", "reset", "removed", "unknown", "cloudSyncOff"] {
        guard case let .ledger(id, parsed, generation, shared, _)? = try SyncInbound.decode(#"{"type":"ledger","ledgerId":"\#(ledger)","state":"\#(state)","generation":"g","shared":true}"#) else { Issue.record("ledger \(state)"); return }
        #expect(id == ledger && parsed.rawValue == state && generation == "g" && shared == true)
    }
    guard case let .ledger(_, _, none, noShared, _)? = try SyncInbound.decode(#"{"type":"ledger","ledgerId":"\#(ledger)","state":"removed"}"#) else { Issue.record("ledger bare"); return }
    #expect(none == nil && noShared == nil)

    let chat = try SyncInbound.decode(#"{"type":"chat","hasMore":false,"events":[{"seq":2,"conversation":"c","turnId":"\#(turn)","deviceId":"\#(device)","payload":{"k":1}}]}"#)
    guard case let .chat(events, more)? = chat else { Issue.record("chat"); return }
    #expect(!more && events.count == 1 && events[0].seq == 2 && events[0].conversation == "c" && events[0].turnId == turn && events[0].deviceId == device)
    #expect(try object(String(decoding: events[0].payload, as: UTF8.self)) == ["k": 1] as NSDictionary)

    guard case let .transfer(transfer)? = try SyncInbound.decode(#"{"type":"transfer","id":"t1","deviceId":"\#(device)"}"#) else { Issue.record("transfer"); return }
    #expect(transfer == ChatTransfer(id: "t1", deviceId: device))

    let location = try SyncInbound.decode(#"{"type":"location","ledgerId":"\#(ledger)","deviceId":"\#(device)","latitude":1.5,"longitude":2.5,"accuracy":10,"at":"2026-10-09T01:02:03.456Z","live":true}"#)
    guard case let .location(update)? = location else { Issue.record("location"); return }
    #expect(update.ledgerId == ledger && update.deviceId == device && update.fix?.latitude == 1.5 && update.fix?.live == true)
    guard case let .location(stopped)? = try SyncInbound.decode(#"{"type":"location","ledgerId":"\#(ledger)","deviceId":"\#(device)"}"#) else { Issue.record("location stop"); return }
    #expect(stopped.fix == nil)

    guard case let .error(code, retryAfter, errorMsg)? = try SyncInbound.decode(#"{"type":"error","code":"RATE_LIMITED","retryAfter":1,"msgId":"m9"}"#) else { Issue.record("error"); return }
    #expect(code == "RATE_LIMITED" && retryAfter == 1 && errorMsg == "m9")
}

@Test func ignoresUnknownMessageTypes() throws {
    guard try SyncInbound.decode(#"{"type":"future.thing","x":1}"#) == nil, try SyncInbound.decode(#"{"nope":true}"#) == nil else { Issue.record("decoded unknown"); return }
    #expect(throws: SyncFrameError.self) { try SyncInbound.decode(#"{"type":"actions"}"#) }
    #expect(throws: SyncFrameError.self) { try SyncInbound.decode(#"{"type":"chat","hasMore":false,"events":[{"seq":2}]}"#) }
}

@Test func socketRequestUsesWebSocketSchemeAndBearerToken() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let request = try await client.socketRequest()
    #expect(request.url?.absoluteString == "ws://\(relay.host)/api/sync/socket")
    #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    let secure = RelayClient(baseURL: URL(string: "https://\(relay.host)")!, actorId: EntityID(), defaults: UserDefaults(suiteName: EntityID().description)!, session: relay.session)
    secure.defaults.set("t", forKey: RelayClient.tokenKey)
    #expect(try await secure.socketRequest().url?.scheme == "wss")
}

@Test func onlyRateLimitedHttp429sReachTheSyncLayer() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let ledger = EntityID()
    _ = try await client.ensureLedger(ledger, shared: true)
    let delays = Mutex<[Duration]>([])
    client.onRateLimited { delay in delays.withLock { $0.append(delay) } }
    for code in ["LOCATE_THROTTLED", "LOCATE_LIMIT_REACHED", "RATE_LIMITED"] {
        relay.withState { $0.locateReply = (429, code, false) }
        _ = try? await client.locate(ledgerId: ledger, deviceId: EntityID())
    }
    #expect(delays.withLock { $0 } == [.seconds(10)])
}
