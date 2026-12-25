import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private let ledger = EntityID(rawValue: 77)
private let trigger = EntityID(rawValue: 501)
private let suggestionId = EntityID(rawValue: 901)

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

private func suggestion(expiresIn seconds: TimeInterval = 600, id: EntityID = suggestionId) -> GroupSuggestion {
    GroupSuggestion(id: id, ledgerId: ledger, intent: .expense, triggerId: trigger, expiresAt: Date().addingTimeInterval(seconds))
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
    guard case let .groupAgentSuggest(suggest)? = try SyncInbound.decode(
        #"{"type":"group.agent.suggest","ledgerId":"77","suggestionId":"901","intent":"nearby","triggerId":"501","expiresAt":1790000600000}"#) else {
        Issue.record("no suggest")
        return
    }
    #expect(suggest == GroupSuggestion(id: suggestionId, ledgerId: ledger, intent: .nearby, triggerId: trigger, expiresAt: Date(timeIntervalSince1970: 1_790_000_600)))
    guard case let .groupAgentTyping(typingLedger, invokedBy, on)? = try SyncInbound.decode(#"{"type":"group.agent.typing","ledgerId":"77","invokedBy":"p1","on":true}"#) else {
        Issue.record("no typing")
        return
    }
    #expect(typingLedger == ledger && invokedBy == "p1" && on)
    guard case let .groupAgentError(error)? = try SyncInbound.decode(#"{"type":"group.agent.error","ledgerId":"77","triggerId":null,"code":"SUGGESTION_EXPIRED"}"#) else {
        Issue.record("no error")
        return
    }
    #expect(error == GroupAgentError(ledgerId: ledger, triggerId: nil, code: .suggestionExpired))

    #expect(throws: (any Error).self) { try SyncInbound.decode(#"{"type":"group.agent.suggest","ledgerId":"77","suggestionId":"901","intent":"none","triggerId":"501","expiresAt":1}"#) }
    #expect(throws: (any Error).self) { try SyncInbound.decode(#"{"type":"group.agent.error","ledgerId":"77","triggerId":null,"code":"NOPE"}"#) }
    #expect(throws: (any Error).self) { try SyncInbound.decode(#"{"type":"group.agent.typing","ledgerId":"77","invokedBy":"p1"}"#) }
}

@Test func encodesARetryOfAFailedMentionAsTheServerReadsIt() throws {
    let retry = try object(.groupAgentRetry(msgId: "t", ledgerId: ledger, triggerId: EntityID(rawValue: 503),
                                            context: GroupRequestContext(locale: "ja-JP", timeZone: "Asia/Tokyo")))
    #expect(retry as NSDictionary == ["type": "group.agent.retry", "msgId": "t", "ledgerId": "77", "id": "503", "locale": "ja-JP", "timeZone": "Asia/Tokyo"])
}

@Test func encodesTheAgentFramesAndTheRequestContextOnSendAndAsk() throws {
    let context = GroupRequestContext(locale: "zh-Hans-CN", timeZone: "Asia/Tokyo")
    let draft = GroupDraft(id: EntityID(rawValue: 9), ledgerId: ledger, body: "@Musubi lunch?", mentions: ["agent"], replyTo: nil, images: [], participantId: "p",
                           senderName: "Me", createdAt: Date())
    let send = try object(.groupSend(msgId: "m", draft: draft, context: context))
    #expect(send["locale"] as? String == "zh-Hans-CN" && send["timeZone"] as? String == "Asia/Tokyo")

    let ask = try object(.groupAgentAsk(msgId: "a", ledgerId: ledger, suggestionId: suggestionId, context: context))
    #expect(ask as NSDictionary == ["type": "group.agent.ask", "msgId": "a", "ledgerId": "77", "suggestionId": "901", "locale": "zh-Hans-CN", "timeZone": "Asia/Tokyo"])
    let dismiss = try object(.groupAgentDismiss(ledgerId: ledger, suggestionId: suggestionId))
    #expect(dismiss as NSDictionary == ["type": "group.agent.dismiss", "ledgerId": "77", "suggestionId": "901"])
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

@Test func publishesSuggestionsPerLedgerAndDropsThemWhenTheyExpire() async throws {
    let (sync, _) = makeSync()
    var updates = sync.suggestions(ledgerId: ledger).makeAsyncIterator()
    var other = sync.suggestions(ledgerId: EntityID(rawValue: 5)).makeAsyncIterator()
    #expect(await updates.next() == [])
    #expect(await other.next() == [])

    try await sync.receive(.groupAgentSuggest(suggestion(expiresIn: 0.2)))
    #expect(await updates.next()?.map(\.id) == [suggestionId])
    #expect(await updates.next() == [])

    try await sync.receive(.groupAgentSuggest(suggestion(expiresIn: -1)))
    #expect(sync.suggestionFeed.value(ledger).isEmpty)
}

@Test func asksOverTheRequestPathAndResolvesOnTheAck() async throws {
    let (sync, wire) = makeSync()
    try await sync.receive(.groupAgentSuggest(suggestion()))
    await #expect(throws: RelayError.offline) { try await sync.ask(ledgerId: ledger, suggestionId: suggestionId) }
    #expect(sync.suggestionFeed.value(ledger).map(\.id) == [suggestionId])
    #expect(wire.frames.isEmpty)
    await online(sync, wire)

    let ask = Task { try await sync.ask(ledgerId: ledger, suggestionId: suggestionId) }
    _ = await eventually { !wire.frames.isEmpty }
    guard case let .groupAgentAsk(msgId, askedLedger, asked, context)? = wire.frames.first else { Issue.record("no ask"); return }
    #expect(askedLedger == ledger && asked == suggestionId && context == .current)
    try await sync.receive(.groupAck(msgId: msgId, id: trigger, seq: 3, ordinal: 1))
    try await ask.value
    #expect(sync.suggestionFeed.value(ledger).isEmpty)
}

@Test func anAgentErrorForThePendingAskFailsItAndReachesTheErrorStream() async throws {
    let (sync, wire) = makeSync()
    var errors = sync.agentErrors(ledgerId: ledger).makeAsyncIterator()
    await online(sync, wire)
    try await sync.receive(.groupAgentSuggest(suggestion()))

    let ask = Task { try await sync.ask(ledgerId: ledger, suggestionId: suggestionId) }
    _ = await eventually { !wire.frames.isEmpty }
    let unrelated = GroupAgentError(ledgerId: ledger, triggerId: EntityID(rawValue: 400), code: .failed)
    try await sync.receive(.groupAgentError(unrelated))
    #expect(await errors.next() == unrelated)

    let refused = GroupAgentError(ledgerId: ledger, triggerId: trigger, code: .quotaExceeded)
    try await sync.receive(.groupAgentError(refused))
    await #expect(throws: refused) { try await ask.value }
    #expect(await errors.next() == refused)
    #expect(sync.suggestionFeed.value(ledger).isEmpty)

    let expired = Task { try await sync.ask(ledgerId: ledger, suggestionId: EntityID(rawValue: 902)) }
    _ = await eventually { wire.frames.count == 2 }
    let gone = GroupAgentError(ledgerId: ledger, triggerId: nil, code: .suggestionExpired)
    try await sync.receive(.groupAgentError(gone))
    await #expect(throws: gone) { try await expired.value }

    await #expect(throws: GroupSyncError.timeout) { try await sync.ask(ledgerId: ledger, suggestionId: suggestionId) }
}

@Test func anAskWithoutAKnownTriggerIgnoresOtherTurnsFailures() async throws {
    let (sync, wire) = makeSync()
    var errors = sync.agentErrors(ledgerId: ledger).makeAsyncIterator()
    await online(sync, wire)
    let ask = Task { try await sync.ask(ledgerId: ledger, suggestionId: suggestionId) }
    _ = await eventually { !wire.frames.isEmpty }

    let otherTurn = GroupAgentError(ledgerId: ledger, triggerId: EntityID(rawValue: 400), code: .failed)
    try await sync.receive(.groupAgentError(otherTurn))
    #expect(await errors.next() == otherTurn)
    let busy = GroupAgentError(ledgerId: ledger, triggerId: nil, code: .busy)
    try await sync.receive(.groupAgentError(busy))
    #expect(await errors.next() == busy)

    let expired = GroupAgentError(ledgerId: ledger, triggerId: nil, code: .suggestionExpired)
    try await sync.receive(.groupAgentError(expired))
    await #expect(throws: expired) { try await ask.value }
}

@Test func dismissDropsTheSuggestionAndSendsOnlyWhenOnline() async throws {
    let (sync, wire) = makeSync()
    try await sync.receive(.groupAgentSuggest(suggestion()))
    await sync.dismiss(ledgerId: ledger, suggestionId: suggestionId)
    #expect(sync.suggestionFeed.value(ledger).isEmpty)
    try await Task.sleep(for: .milliseconds(30))
    #expect(wire.frames.isEmpty)

    await online(sync, wire)
    try await sync.receive(.groupAgentSuggest(suggestion()))
    await sync.dismiss(ledgerId: ledger, suggestionId: suggestionId)
    #expect(await eventually { wire.frames.count == 1 })
    guard case let .groupAgentDismiss(dismissedLedger, dismissed)? = wire.frames.first else { Issue.record("no dismiss"); return }
    #expect(dismissedLedger == ledger && dismissed == suggestionId)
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

@Test func theAccountCarriesTheGroupAgentSettingsAndThePutStoresThem() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (_, account) = try await phone.signIn("alice")
    #expect(account.groupSuggestions == nil && !account.cloudAI)

    #expect(try await phone.client.setGroupAgent(suggestions: true, cloudAI: true) == GroupAgentSettings(groupSuggestions: true, cloudAI: true))
    let stored = try #require(try await phone.client.account())
    #expect(stored.groupSuggestions == true && stored.cloudAI)

    #expect(try await phone.client.setGroupAgent(suggestions: nil, cloudAI: false) == GroupAgentSettings(groupSuggestions: nil, cloudAI: false))
    let reset = try #require(try await phone.client.account())
    #expect(reset.groupSuggestions == nil && !reset.cloudAI)
}

@Test func anAccountNeedsBothGroupAgentKeys() throws {
    let base = #""userId":"u","deviceIds":[],"ledgerIds":[],"cloudSync":false"#
    #expect(throws: (any Error).self) { try JSONDecoder().decode(RelayAccount.self, from: Data(#"{\#(base),"groupSuggestions":null}"#.utf8)) }
    #expect(throws: (any Error).self) { try JSONDecoder().decode(RelayAccount.self, from: Data(#"{\#(base),"cloudAI":true}"#.utf8)) }
    let account = try JSONDecoder().decode(RelayAccount.self, from: Data(#"{\#(base),"groupSuggestions":null,"cloudAI":true}"#.utf8))
    #expect(account.groupSuggestions == nil && account.cloudAI)
    #expect(throws: (any Error).self) { try JSONDecoder().decode(GroupAgentSettings.self, from: Data(#"{"cloudAI":true}"#.utf8)) }
}
