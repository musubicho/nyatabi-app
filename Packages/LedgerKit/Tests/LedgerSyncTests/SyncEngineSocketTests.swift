import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

final class ManualTime: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero
    private var sleepers: [(id: Int, until: Duration, continuation: CheckedContinuation<Void, Error>)] = []
    private var requests: [Duration] = []

    var timing: SyncTiming { SyncTiming(now: { [self] in now }, sleep: { [self] in try await sleep($0) }) }
    var now: ContinuousClock.Instant { lock.withLock { start + elapsed } }
    var naps: [Duration] { lock.withLock { requests } }

    func sleep(_ duration: Duration) async throws {
        let id = lock.withLock { requests.append(duration); return requests.count }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let cancelled = lock.withLock {
                    if Task.isCancelled { return true }
                    sleepers.append((id, elapsed + duration, continuation))
                    return false
                }
                if cancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index).continuation
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    func advance(_ duration: Duration) {
        let due = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            elapsed += duration
            let due = sleepers.filter { $0.until <= elapsed }
            sleepers.removeAll { $0.until <= elapsed }
            return due.map(\.continuation)
        }
        due.forEach { $0.resume() }
    }
}

func eventually(_ condition: () async throws -> Bool) async rethrows -> Bool {
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if try await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return try await condition()
}

struct Peer {
    let store: LedgerStore
    let client: RelayClient
    let engine: SyncEngine
    let time = ManualTime()

    init(_ relay: FakeRelay) throws {
        let actor = EntityID()
        store = try LedgerStore.inMemory(actorId: actor)
        let client = makeClient(relay, actorId: actor)
        self.client = client
        engine = SyncEngine(store: store, client: client, transport: { relay.transport(for: client) }, timing: time.timing)
    }

    func online() async -> Bool { await engine.connection == .online }
}

private func draft(_ ledgerId: EntityID, payer: EntityID, merchant: String) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: 1200)])
}

private func merchants(_ store: LedgerStore) throws -> [String] {
    try store.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense WHERE deletedAt IS NULL ORDER BY merchant") }
}

struct Pair {
    let relay = FakeRelay()
    let a: Peer
    let b: Peer
    let ledgerId: EntityID
    let me: Participant

    init() async throws {
        a = try Peer(relay)
        b = try Peer(relay)
        let (ledger, me) = try a.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
        try a.store.createExpense(draft(ledger.id, payer: me.id, merchant: "晚饭"))
        try await syncOverHTTP(a.store, a.client, ledger.id)
        _ = try await b.client.redeem(token: a.client.createInvite(ledgerId: ledger.id, kind: .link).token)
        try await syncOverHTTP(b.store, b.client, ledger.id)
        ledgerId = ledger.id
        self.me = me
    }

    func messages() -> [String: Int] { relay.withState { $0.clientMessages } }

    func write(_ merchants: [String], announce: Bool = true) async throws {
        if !announce { relay.withState { $0.sockets.forEach { $0.subscribed = false } } }
        for merchant in merchants { try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: merchant)) }
        try await syncOverHTTP(a.store, a.client, ledgerId)
        if !announce { relay.withState { $0.sockets.forEach { $0.subscribed = true } } }
    }

    func serverSeq() -> Int64 { relay.withState { $0.lastSeq(ledgerId.description.lowercased()) } }
}

func run(_ peer: Peer) -> Task<Void, Never> {
    Task { await peer.engine.run() }
}

@Test func upgradeRefusalPausesSyncAndPreservesOfflineEdits() async throws {
    let pair = try await Pair()
    try pair.a.store.createExpense(draft(pair.ledgerId, payer: pair.me.id, merchant: "Offline edit"))
    let pending = try pair.a.store.pendingUploads(limit: 100).map(\.id)
    #expect(!pending.isEmpty)
    pair.relay.withState { $0.upgradeRequired = true }
    let task = run(pair.a)
    defer { task.cancel() }
    #expect(await eventually { await pair.a.engine.status == .upgradeRequired })
    let epoch = await pair.a.engine.epoch
    pair.a.time.advance(.seconds(120))
    #expect(await pair.a.engine.epoch == epoch)
    #expect(try pair.a.store.pendingUploads(limit: 100).map(\.id) == pending)
    await #expect(throws: RelayError.upgradeRequired) { try await pair.a.engine.waitOnline() }
    await #expect(throws: RelayError.upgradeRequired) { try await pair.a.engine.agentConnection() }
    pair.relay.withState { $0.upgradeRequired = false }
    try await pair.a.client.checkCompatibility()
    await pair.a.engine.refresh()
    #expect(await eventually { await pair.a.online() })
    pair.a.time.advance(.seconds(1))
    #expect(try await eventually { try pair.a.store.pendingUploads(limit: 100).isEmpty })
}

@Test func reconnectingWithNothingNewSendsOnlyOneHello() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    let before = pair.messages()
    pair.relay.dropSockets()
    #expect(await eventually { pair.b.time.naps.count == 1 })
    pair.b.time.advance(.seconds(2))
    #expect(await eventually { await pair.b.online() && pair.messages()["hello", default: 0] == before["hello", default: 0] + 1 })
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.messages().filter { $0.value != before[$0.key] } == ["hello": before["hello", default: 0] + 1])
}

@Test func liveActionsAreAppliedWithoutAnyClientMessage() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    let before = pair.messages()
    try await pair.write(["一", "二", "三"])
    #expect(try await eventually { try merchants(pair.b.store).count == 4 })
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq() })
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.messages() == before)
}

@Test func aGapIsFilledWithExactlyOneFetch() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    try await pair.write(["missed"], announce: false)
    try await pair.write(["seen"])
    #expect(try await eventually { try merchants(pair.b.store) == ["missed", "seen", "晚饭"] })
    #expect(try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq())
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.messages()["fetch"] == 1)
}

@Test func aFetchDroppedByTheRateLimitIsRecoveredWithOneHelloAfterTheCooldown() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    let hellos = pair.messages()["hello", default: 0]
    try await pair.write(["missed"], announce: false)
    pair.relay.withState { $0.rateLimitedMessages = 1 }
    try await pair.write(["seen"])
    #expect(await eventually { pair.b.time.naps == [.seconds(1)] })
    pair.relay.injectSocketError(code: "RATE_LIMITED", retryAfter: 1)
    try await Task.sleep(for: .milliseconds(50))
    #expect(try merchants(pair.b.store) == ["晚饭"])
    #expect(pair.messages()["hello"] == hellos)
    pair.b.time.advance(.seconds(1))
    #expect(try await eventually { try merchants(pair.b.store) == ["missed", "seen", "晚饭"] })
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq() })
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.messages()["hello"] == hellos + 1)
    #expect(pair.messages()["fetch"] == 1)
}

@Test func aReplacementEngineOnTheSameClientStillCoolsDownOnHTTPRateLimits() async throws {
    let relay = FakeRelay()
    let store = try LedgerStore.inMemory()
    let client = makeClient(relay, actorId: store.actorId)
    let ledger = EntityID()
    _ = try await client.ensureLedger(ledger, shared: true)
    relay.withState { $0.locateReply = (429, "RATE_LIMITED", false) }
    for _ in 0..<2 {
        let engine = SyncEngine(store: store, client: client, transport: { relay.transport(for: client) }, timing: ManualTime().timing)
        let task = Task { await engine.run() }
        #expect(await eventually { await engine.connection == .online })
        _ = try? await client.locate(ledgerId: ledger, deviceId: EntityID())
        #expect(await eventually { await engine.cooldownUntil != nil })
        task.cancel()
        await task.value
    }
}

@Test func refreshingWhileOnlineSendsOneHello() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    let hellos = pair.messages()["hello", default: 0]
    await pair.b.engine.refresh()
    #expect(await eventually { await pair.b.online() })
    #expect(pair.messages()["hello"] == hellos + 1)
    #expect(pair.messages().keys.sorted() == ["hello"])
}

@Test func foregroundRightAfterConnectingSkipsTheHello() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    let hellos = pair.messages()["hello", default: 0]
    await pair.b.engine.refreshOnForeground()
    #expect(pair.messages()["hello"] == hellos)
    pair.b.time.advance(.seconds(5))
    await pair.b.engine.refreshOnForeground()
    #expect(await eventually { pair.messages()["hello"] == hellos + 1 })
}

@Test func aCooldownHoldsEveryMessageUntilItEnds() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    pair.relay.injectSocketError(code: "RATE_LIMITED", retryAfter: 5)
    #expect(await eventually { await pair.b.engine.cooldownUntil != nil })
    let before = pair.messages()
    let refresh = Task { await pair.b.engine.refresh() }
    #expect(await eventually { pair.b.time.naps == [.seconds(5)] })
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.messages() == before)
    pair.b.time.advance(.seconds(5))
    await refresh.value
    #expect(await eventually { pair.messages()["hello"] == before["hello", default: 0] + 1 })
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.messages()["hello"] == before["hello", default: 0] + 1)
}

@Test func backoffGrowsUntilAConnectionStaysUpForThirtySeconds() async throws {
    let pair = try await Pair()
    pair.relay.withState { $0.offline = true }
    let task = run(pair.b)
    defer { task.cancel() }
    func nap(_ index: Int, _ base: Int) async -> Bool {
        guard await eventually({ pair.b.time.naps.count > index }) else { return false }
        let nap = pair.b.time.naps[index]
        return nap >= .seconds(base) && nap <= .seconds(base) + .milliseconds(500)
    }
    #expect(await nap(0, 1))
    try await Task.sleep(for: .milliseconds(50))
    #expect(pair.b.time.naps.count == 1)
    pair.b.time.advance(.milliseconds(1500))
    #expect(await nap(1, 2))
    pair.relay.withState { $0.offline = false }
    pair.b.time.advance(.milliseconds(2500))
    #expect(await eventually { await pair.b.online() })
    try await pair.write(["live"])
    #expect(try await eventually { try merchants(pair.b.store).contains("live") })
    pair.relay.dropSockets()
    #expect(await nap(2, 4))
    pair.b.time.advance(.milliseconds(4500))
    #expect(await eventually { await pair.b.online() })
    pair.b.time.advance(.seconds(30))
    pair.relay.dropSockets()
    #expect(await nap(3, 1))
}

@Test func anUnknownLedgerIsRegisteredOnce() async throws {
    let pair = try await Pair()
    let generation = try #require(try pair.b.store.syncLedgers().first?.generation)
    pair.relay.eraseReplica(pair.ledgerId)
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.generation.map { $0 != generation } == true })
    #expect(pair.messages()["register"] == 1)
    #expect(try pair.b.store.syncLedgers().first?.state == .active)
}

@Test func anApplyThatNeverCommittedIsReceivedAgainOnTheNextHello() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    let cursor = try #require(try pair.b.store.syncLedgers().first?.cursor)
    try await pair.b.store.writer.write { try $0.execute(sql: "CREATE TEMP TRIGGER killed BEFORE UPDATE OF cursor ON syncLedger BEGIN SELECT RAISE(ABORT, 'killed'); END") }
    try await pair.write(["lost"])
    #expect(await eventually { pair.b.time.naps.count == 1 })
    #expect(try merchants(pair.b.store) == ["晚饭"])
    #expect(try pair.b.store.syncLedgers().first?.cursor == cursor)
    try await pair.b.store.writer.write { try $0.execute(sql: "DROP TRIGGER killed") }
    pair.b.time.advance(.seconds(2))
    #expect(try await eventually { try merchants(pair.b.store) == ["lost", "晚饭"] })
    #expect(try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq())
}

@Test func companionsResetOnEachConnectionAndWhenTheLedgerIsRemoved() async throws {
    let pair = try await Pair()
    let seen = Mutex<[String]>([])
    await pair.b.engine.onCompanionReset { ledgerId in seen.withLock { $0.append("reset \(ledgerId.map { _ in "ledger" } ?? "all")") } }
    await pair.b.engine.onCompanionLocation { _ in seen.withLock { $0.append("location") } }
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    pair.relay.withState { relay in
        relay.sockets.forEach { $0.deliver("location", ["ledgerId": pair.ledgerId.description, "deviceId": pair.a.store.actorId.description]) }
    }
    pair.relay.remove(device: pair.b.store.actorId, from: pair.ledgerId)
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.state == .removed })
    #expect(seen.withLock { $0 } == ["reset all", "location", "reset ledger"])
}

@Test func aJoinCalledBeforeTheEngineRunsWaitsForTheCallerToStartIt() async throws {
    let pair = try await Pair()
    let late = try Peer(pair.relay)
    let token = try await pair.a.client.createInvite(ledgerId: pair.ledgerId, kind: .link).token
    let joining = Task { try await late.engine.join(token: token) }
    try await Task.sleep(for: .milliseconds(50))
    let task = run(late)
    defer { task.cancel() }
    #expect(try await joining.value == pair.ledgerId)
    #expect(try merchants(late.store) == ["晚饭"])
}

@Test func refreshLeavesIdentityLostAndTriesOnce() async throws {
    let pair = try await Pair()
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(await eventually { await pair.b.online() })
    pair.relay.dropSockets(with: RelayError.identityLost)
    #expect(await eventually { await pair.b.engine.status == .identityLost })
    await #expect(throws: RelayError.identityLost) { try await pair.b.engine.sync(ledgerId: pair.ledgerId) }
    await pair.b.engine.refresh()
    #expect(await eventually { await pair.b.online() })
    pair.relay.dropSockets(with: RelayError.identityLost)
    #expect(await eventually { await pair.b.engine.connection == .identityLost })
}

@Test func aPeerThatWasAwayCatchesUpAcrossSeqsLeftByOverwrittenRows() async throws {
    let pair = try await Pair()
    let ledger = pair.ledgerId.description.lowercased()
    pair.relay.withState { $0.sockets.forEach { $0.subscribed = false } }
    let first = try pair.a.store.createExpense(draft(pair.ledgerId, payer: pair.me.id, merchant: "早饭"))
    try pair.a.store.createExpense(draft(pair.ledgerId, payer: pair.me.id, merchant: "午饭"))
    try await syncOverHTTP(pair.a.store, pair.a.client, pair.ledgerId)
    let version = try pair.a.store.editableExpense(id: first.id).version
    _ = try pair.a.store.updateExpense(id: first.id, draft(pair.ledgerId, payer: pair.me.id, merchant: "宵夜"), expectedVersion: version)
    try await syncOverHTTP(pair.a.store, pair.a.client, pair.ledgerId)
    pair.relay.withState { $0.sockets.forEach { $0.subscribed = true } }
    let rows = pair.relay.withState { $0.log[ledger]!.map(\.seq) }
    #expect(rows.count < Int(pair.serverSeq()))
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(try await eventually { try merchants(pair.b.store) == ["午饭", "宵夜", "晚饭"] })
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq() })
}

@Test func anExpenseThatArrivesBeforeItsRenamedPayerIsParkedThenApplied() async throws {
    let pair = try await Pair()
    pair.relay.withState { $0.sockets.forEach { $0.subscribed = false }; $0.socketPageSize = 1 }
    let guest = try pair.a.store.addParticipant(ledgerId: pair.ledgerId, name: "阿明")
    try pair.a.store.createExpense(draft(pair.ledgerId, payer: guest.id, merchant: "冰淇淋"))
    try pair.a.store.setParticipantGuest(id: guest.id, isGuest: true)
    try await syncOverHTTP(pair.a.store, pair.a.client, pair.ledgerId)
    pair.relay.withState { $0.sockets.forEach { $0.subscribed = true } }
    let task = run(pair.b)
    defer { task.cancel() }
    #expect(try await eventually { try merchants(pair.b.store) == ["冰淇淋", "晚饭"] })
    #expect(try await eventually { try pair.b.store.syncLedgers().first?.cursor == pair.serverSeq() })
    #expect(try pair.b.store.parkedActionCount() == 0)
}

@Test func theWritersCursorFollowsTheRangeInItsAck() async throws {
    let pair = try await Pair()
    let task = run(pair.a)
    defer { task.cancel() }
    #expect(await eventually { await pair.a.online() })
    try pair.a.store.createExpense(draft(pair.ledgerId, payer: pair.me.id, merchant: "咖啡"))
    #expect(try await eventually {
        pair.a.time.advance(.milliseconds(250))
        return try pair.a.store.pendingUploads(limit: 10).isEmpty
    })
    #expect(try await eventually { try pair.a.store.syncLedgers().first?.cursor == pair.serverSeq() })
}
