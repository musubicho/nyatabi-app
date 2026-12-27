import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private let ledger = EntityID(rawValue: 77)
private let trigger = EntityID(rawValue: 501)

private final class Wire: Sendable {
    let sent = Mutex<[SyncOutbound]>([])
    var frames: [SyncOutbound] { sent.withLock { $0 } }
    func clear() { sent.withLock { $0.removeAll() } }
}

private func makeSync() -> (GroupSync, Wire) {
    let wire = Wire()
    let sync = GroupSync(store: try! GroupStore.inMemory(), deviceId: EntityID(rawValue: 1), draftDirectory: FileManager.default.temporaryDirectory,
                         timing: GroupTiming(ackTimeout: .milliseconds(300)), uploader: { _, _, _ in })
    sync.link.withLock { $0 = { message in wire.sent.withLock { $0.append(message) } } }
    return (sync, wire)
}

private func online(_ sync: GroupSync, _ wire: Wire) async {
    await sync.handshaking()
    await sync.connected()
    _ = await eventually { await sync.isOnline }
    wire.clear()
}

private func object(_ message: SyncOutbound) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(message.encoded().utf8)) as? [String: Any])
}

private func agentRow(kind: String, extra: String) -> String {
    #"{"id":"502","ordinal":2,"seq":2,"senderUserId":null,"senderDeviceId":"0","senderParticipantId":"agent","senderName":"Musubi","kind":"\#(kind)","body":"","mentions":[],"replyTo":"501","images":[],"location":null,"reactions":{},"createdAt":1000,"editedAt":null,"deletedAt":null,\#(extra)}"#
}

private let agentInfo = #""agent":{"invokedBy":"p1","invokedByUserId":"u1","points":3,"triggerId":"501"}"#

private func decodeRows(_ rows: String) throws -> [GroupMessage] {
    guard case let .group(_, _, messages, _)? = try SyncInbound.decode(#"{"type":"group","ledgerId":"77","prevSeq":0,"messages":[\#(rows)]}"#) else {
        Issue.record("no group frame")
        return []
    }
    return messages
}

@Test func decodesAgentRepliesAndCardsFromTheGroupFrame() throws {
    let card = #"\#(agentInfo),"card":{"kind":"proposal","tool":"propose_expense","payload":"{\"merchant\":\"Ramen\"}","targetLedgerId":null},"cardState":"accepted","resolvedBy":"p1""#
    let reply = #"\#(agentInfo),"card":null,"cardState":null,"resolvedBy":null"#
    let rows = try decodeRows([agentRow(kind: "agentCard", extra: card), agentRow(kind: "text", extra: reply)].joined(separator: ","))
    #expect(rows.map(\.isAgent) == [true, true])
    #expect(rows[0].kind == .agentCard && rows[0].senderDeviceId == EntityID(rawValue: 0))
    #expect(rows[0].agent == GroupAgentInfo(invokedBy: "p1", invokedByUserId: "u1", points: 3, triggerId: trigger))
    #expect(rows[0].card == GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: #"{"merchant":"Ramen"}"#))
    #expect(rows[0].cardState == .accepted && rows[0].resolvedBy == "p1")
    #expect(rows[1].kind == .text && rows[1].agent?.points == 3 && rows[1].card == nil && rows[1].cardState == nil)
}

@Test func decodesWhoPaidForAnAgentReplyAndKeepsOlderRowsWithout() throws {
    let paid = #""agent":{"invokedBy":"p1","invokedByUserId":"u1","points":8,"triggerId":"501","runId":"r1","paidBy":[{"userId":"u1","participantId":"p1","points":3},{"userId":"u2","participantId":null,"points":5}]},"card":null,"cardState":null"#
    let old = #"\#(agentInfo),"card":null,"cardState":null"#
    let rows = try decodeRows([agentRow(kind: "text", extra: paid), agentRow(kind: "text", extra: old)].joined(separator: ","))
    #expect(rows[0].agent?.paidBy == [GroupAgentPayment(userId: "u1", participantId: "p1", points: 3), GroupAgentPayment(userId: "u2", participantId: nil, points: 5)])
    #expect(rows[0].agent?.points == 8)
    #expect(rows[1].agent == GroupAgentInfo(invokedBy: "p1", invokedByUserId: "u1", points: 3, triggerId: trigger))
    #expect(rows[1].agent?.paidBy == nil)
    let stored = try JSONDecoder().decode(GroupAgentInfo.self, from: Data(#"{"invokedBy":"p1","invokedByUserId":"u1","points":3,"triggerId":501}"#.utf8))
    #expect(stored.paidBy == nil)
    #expect(try JSONDecoder().decode(GroupAgentInfo.self, from: JSONEncoder().encode(rows[0].agent)) == rows[0].agent)
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "text", extra: paid.replacingOccurrences(of: #""points":3}"#, with: #""points":"3"}"#))) }
}

@Test func rejectsAgentRowsThatDoNotCarryTheirFields() {
    let card = #""card":{"kind":"proposal","tool":"propose_expense","payload":"{}","targetLedgerId":null},"cardState":"pending""#
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "agentCard", extra: #"\#(agentInfo),"card":null,"cardState":"pending""#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "agentCard", extra: #""agent":null,\#(card)"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "agentCard", extra: #"\#(agentInfo),\#(card.replacingOccurrences(of: "pending", with: "drafting"))"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "agentCard", extra: #"\#(agentInfo),\#(card.replacingOccurrences(of: "proposal", with: "ledgerProposal"))"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "agentCard", extra: #"\#(agentInfo),\#(card.replacingOccurrences(of: "\"{}\"", with: "{}"))"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "text", extra: #""agent":{"invokedBy":"p1","points":3,"triggerId":"501"}"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "text", extra: #""agent":null,"card":null,"cardState":null"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "text", extra: #"\#(agentInfo),\#(card)"#)) }
    #expect(throws: (any Error).self) { try decodeRows(agentRow(kind: "text", extra: #"\#(agentInfo),"card":null,"cardState":"pending""#)) }
}

@Test func decodesTheAgentFramesStrictly() throws {
    // An old server's suggestion frame is ignored, not an error that drops the connection.
    #expect(try SyncInbound.decode(#"{"type":"group.agent.suggest","ledgerId":"77","suggestionId":"901","intent":"nearby","triggerId":"501","expiresAt":1}"#) == nil)
    guard case let .groupAgentTyping(typingLedger, invokedBy, on)? = try SyncInbound.decode(#"{"type":"group.agent.typing","ledgerId":"77","invokedBy":"p1","on":true}"#) else {
        Issue.record("no typing")
        return
    }
    #expect(typingLedger == ledger && invokedBy == "p1" && on)
    guard case let .groupAgentError(error)? = try SyncInbound.decode(#"{"type":"group.agent.error","ledgerId":"77","triggerId":null,"code":"AGENT_BUSY"}"#) else {
        Issue.record("no error")
        return
    }
    #expect(error == GroupAgentError(ledgerId: ledger, triggerId: nil, code: .busy))
    #expect(throws: (any Error).self) { try SyncInbound.decode(#"{"type":"group.agent.error","ledgerId":"77","triggerId":null,"code":"NOPE"}"#) }
    #expect(throws: (any Error).self) { try SyncInbound.decode(#"{"type":"group.agent.typing","ledgerId":"77","invokedBy":"p1"}"#) }
}

@Test func encodesTheAgentFramesAndTheRequestContextOnSend() throws {
    let context = GroupRequestContext(locale: "zh-Hans-CN", timeZone: "Asia/Tokyo")
    let draft = GroupDraft(id: EntityID(rawValue: 9), ledgerId: ledger, body: "@Musubi lunch?", mentions: ["agent"], replyTo: nil, images: [], participantId: "p",
                           senderName: "Me", createdAt: Date())
    let send = try object(.groupSend(msgId: "m", draft: draft, context: context))
    #expect(send["locale"] as? String == "zh-Hans-CN" && send["timeZone"] as? String == "Asia/Tokyo")

    let resolve = try object(.groupAgentResolve(msgId: "r", ledgerId: ledger, id: EntityID(rawValue: 502), state: .accepted))
    #expect(resolve as NSDictionary == ["type": "group.agent.resolve", "msgId": "r", "ledgerId": "77", "id": "502", "state": "accepted"])

    let current = GroupRequestContext.current
    #expect(!current.locale.isEmpty && current.locale.count <= 35 && TimeZone(identifier: current.timeZone) != nil)
}

@Test func queuedSendsCarryTheCurrentLocaleAndTimeZone() async throws {
    let (sync, wire) = makeSync()
    await online(sync, wire)
    try await sync.send(ledgerId: ledger, body: "hi", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    _ = await eventually { !wire.frames.isEmpty }
    guard case let .groupSend(_, _, context)? = wire.frames.first else { Issue.record("no send"); return }
    #expect(context == .current)
}

@Test func serverAndLocalRunFailuresReachTheErrorStream() async throws {
    let (sync, wire) = makeSync()
    var errors = sync.agentErrors(ledgerId: ledger).makeAsyncIterator()
    await online(sync, wire)
    let server = GroupAgentError(ledgerId: ledger, triggerId: EntityID(rawValue: 400), code: .failed)
    try await sync.receive(.groupAgentError(server))
    #expect(await errors.next() == server)
    let local = GroupAgentError(ledgerId: ledger, triggerId: trigger, code: .quotaExceeded)
    sync.reportAgentError(local)
    #expect(await errors.next() == local)
}

@Test func aLocalRunPostsOverTheRequestPathAndShowsTypingHereAndToOthers() async throws {
    let (sync, wire) = makeSync()
    await online(sync, wire)
    await sync.setAgentTyping(ledgerId: ledger, participantId: "p1", on: true)
    #expect(sync.typingFeed.value(ledger) == ["p1"])
    #expect(await eventually { wire.frames.count == 1 })
    guard case let .groupAgentTyping(typingLedger, participant, on)? = wire.frames.first else { Issue.record("no typing"); return }
    #expect(typingLedger == ledger && participant == "p1" && on)
    await sync.setAgentTyping(ledgerId: ledger, participantId: "p1", on: false)
    #expect(sync.typingFeed.value(ledger).isEmpty)

    let reply = try GroupAgentPost(ledgerId: ledger, runId: EntityID(rawValue: 900), triggerId: trigger,
                                   reply: Data(#"[{"id":"11","kind":"text","body":"hi"}]"#.utf8), enriching: nil)
    let posting = Task { try await sync.postAgentReply(reply) }
    #expect(await eventually { wire.frames.count == 3 })
    guard case let .groupAgentPost(msgId, _)? = wire.frames.last else { Issue.record("no post"); return }
    try await sync.receive(.groupAck(msgId: msgId, id: EntityID(rawValue: 11), seq: 4, ordinal: 2))
    try await posting.value
}

@Test func deliveredResolvesWhenTheQueuedMentionIsAckedOrFails() async throws {
    let (sync, wire) = makeSync()
    await online(sync, wire)
    let sent = try await sync.send(ledgerId: ledger, body: "@Musubi hi", mentions: ["agent"], replyTo: nil, images: [], participantId: "p1", senderName: "Rin")
    let waiting = Task { await sync.delivered(sent) }
    #expect(await eventually { !wire.frames.isEmpty })
    try await sync.receive(.groupAck(msgId: GroupSync.sendMsgId(sent), id: sent, seq: 1, ordinal: 1))
    #expect(await waiting.value)

    let failing = try await sync.send(ledgerId: ledger, body: "@Musubi again", mentions: ["agent"], replyTo: nil, images: [], participantId: "p1", senderName: "Rin")
    let failed = Task { await sync.delivered(failing) }
    #expect(await eventually { wire.frames.count == 2 })
    await sync.failed(msgId: GroupSync.sendMsgId(failing), code: "FORBIDDEN")
    #expect(await failed.value == false)
}

@Test func resolveWaitsForTheAckAndSurfacesARefusal() async throws {
    let (sync, wire) = makeSync()
    let card = EntityID(rawValue: 502)
    await #expect(throws: RelayError.offline) { try await sync.resolve(ledgerId: ledger, id: card, state: .accepted) }
    await online(sync, wire)

    let accept = Task { try await sync.resolve(ledgerId: ledger, id: card, state: .accepted) }
    _ = await eventually { wire.frames.count == 1 }
    guard case let .groupAgentResolve(msgId, _, id, state)? = wire.frames.last else { Issue.record("no resolve"); return }
    #expect(id == card && state == .accepted)
    try await sync.receive(.groupAck(msgId: msgId, id: card, seq: 4, ordinal: 2))
    try await accept.value

    let refused = Task { try await sync.resolve(ledgerId: ledger, id: card, state: .dismissed) }
    _ = await eventually { wire.frames.count == 2 }
    guard case let .groupAgentResolve(refusedId, _, _, _)? = wire.frames.last else { Issue.record("no resolve"); return }
    await sync.failed(msgId: refusedId, code: "FORBIDDEN")
    await #expect(throws: GroupSyncError.rejected("FORBIDDEN")) { try await refused.value }
}

@Test func resolveWeatherTellsWhetherThisTapSettledTheCard() async throws {
    let (sync, wire) = makeSync()
    let card = EntityID(rawValue: 701)
    await online(sync, wire)
    let first = Task { try await sync.resolveWeather(ledgerId: ledger, id: card, participantId: "p1", state: .accepted) }
    _ = await eventually { wire.frames.count == 1 }
    guard case let .groupWeatherResolve(msgId, _, id, participant, state)? = wire.frames.last else { Issue.record("no resolve"); return }
    #expect(id == card && participant == "p1" && state == .accepted)
    try await sync.receive(.groupAck(msgId: msgId, id: card, seq: 5, ordinal: 3, changed: true))
    #expect(try await first.value)

    let late = Task { try await sync.resolveWeather(ledgerId: ledger, id: card, participantId: "p2", state: .dismissed) }
    _ = await eventually { wire.frames.count == 2 }
    guard case let .groupWeatherResolve(lateId, _, _, _, _)? = wire.frames.last else { Issue.record("no resolve"); return }
    try await sync.receive(.groupAck(msgId: lateId, id: card, seq: 5, ordinal: 3, changed: false))
    #expect(try await late.value == false)
}

@Test func anAckFromAnOlderServerCountsAsAChange() throws {
    let frame = try SyncInbound.decode(#"{"type":"group.ack","msgId":"m","id":"701","seq":5,"ordinal":3}"#)
    guard case let .groupAck(_, _, _, _, changed)? = frame else { Issue.record("no ack"); return }
    #expect(changed)
    guard case let .groupAck(_, _, _, _, unchanged)? = try SyncInbound.decode(#"{"type":"group.ack","msgId":"m","id":"701","seq":5,"ordinal":3,"changed":false}"#) else { Issue.record("no ack"); return }
    #expect(!unchanged)
}

@Test func typingFollowsTheFramesAndClearsOnReconnect() async throws {
    let (sync, wire) = makeSync()
    var typing = sync.agentTyping(ledgerId: ledger).makeAsyncIterator()
    #expect(await typing.next() == [])
    await online(sync, wire)
    try await sync.receive(.groupAgentTyping(ledgerId: ledger, invokedBy: "p1", on: true))
    #expect(await typing.next() == ["p1"])
    try await sync.receive(.groupAgentTyping(ledgerId: ledger, invokedBy: "p1", on: false))
    #expect(await typing.next() == [])

    try await sync.receive(.groupAgentTyping(ledgerId: ledger, invokedBy: "p2", on: true))
    #expect(await typing.next() == ["p2"])
    await sync.disconnected()
    #expect(await typing.next() == [])
    try await sync.receive(.groupAgentTyping(ledgerId: ledger, invokedBy: "p2", on: true))
    #expect(await typing.next() == ["p2"])
    await sync.handshaking()
    #expect(await typing.next() == [])
}

@Test func theAccountCarriesCloudAIAndThePutStoresIt() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (_, account) = try await phone.signIn("alice")
    #expect(!account.cloudAI)

    #expect(try await phone.client.setGroupAgent(cloudAI: true) == GroupAgentSettings(cloudAI: true))
    #expect(try #require(try await phone.client.account()).cloudAI)
    #expect(try await phone.client.setGroupAgent(cloudAI: false) == GroupAgentSettings(cloudAI: false))
    #expect(try #require(try await phone.client.account()).cloudAI == false)
}

@Test func anAccountNeedsCloudAIButNotTheRetiredSuggestionsKey() throws {
    let base = #""userId":"u","deviceIds":[],"ledgerIds":[],"cloudSync":false"#
    #expect(throws: (any Error).self) { try JSONDecoder().decode(RelayAccount.self, from: Data(#"{\#(base),"groupSuggestions":null}"#.utf8)) }
    #expect(try JSONDecoder().decode(RelayAccount.self, from: Data(#"{\#(base),"cloudAI":true}"#.utf8)).cloudAI)
    #expect(try JSONDecoder().decode(RelayAccount.self, from: Data(#"{\#(base),"groupSuggestions":true,"cloudAI":true}"#.utf8)).cloudAI)
    #expect(throws: (any Error).self) { try JSONDecoder().decode(GroupAgentSettings.self, from: Data(#"{"groupSuggestions":null}"#.utf8)) }
}
