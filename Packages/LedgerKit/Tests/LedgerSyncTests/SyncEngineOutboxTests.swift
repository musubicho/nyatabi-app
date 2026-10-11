import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private func draft(_ ledgerId: EntityID, payer: EntityID, merchant: String) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: 1200)])
}

private func merchants(_ store: LedgerStore) throws -> [String] {
    try store.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense WHERE deletedAt IS NULL ORDER BY merchant") }
}

private func sharedPair(_ relay: FakeRelay) async throws -> (SyncDevice, SyncDevice, EntityID, Participant) {
    let a = try await SyncDevice(relay)
    let b = try await SyncDevice(relay)
    let (ledger, me) = try a.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try a.store.createExpense(draft(ledger.id, payer: me.id, merchant: "晚饭"))
    try await a.engine.share(ledgerId: ledger.id)
    try await b.engine.join(token: a.client.createInvite(ledgerId: ledger.id, kind: .link).token)
    return (a, b, ledger.id, me)
}

private func messages(_ relay: FakeRelay) -> [String: Int] { relay.withState { $0.clientMessages } }

private func settled(_ device: SyncDevice) async throws {
    device.time.advance(SyncEngine.outboxWindow)
    #expect(try await eventually { try device.store.pendingUploads(limit: 1).isEmpty })
    try await Task.sleep(for: .milliseconds(50))
}

private func windowOpens(_ device: SyncDevice, after naps: Int) async -> Bool {
    await eventually { device.time.naps.count > naps }
}

@Test func oneLocalWriteSendsExactlyOnePushAndTouchesNoOtherLedger() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    let (other, _) = try a.store.createLedger(name: "Other", currency: "JPY", myName: "innei")
    try await a.engine.share(ledgerId: other.id)
    try await settled(a)
    let before = messages(relay)
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    #expect(await a.engine.status == .syncing)
    a.time.advance(SyncEngine.outboxWindow)
    #expect(try await eventually { try merchants(b.store).contains("便利店") })
    #expect(await eventually { await a.engine.status == .idle })
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay).filter { $0.value != before[$0.key] } == ["push": before["push", default: 0] + 1])
    #expect(try a.store.pendingUploads(limit: 10).isEmpty)
}

@Test func twoWritesInsideTheWindowShareOnePush() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    let pushes = messages(relay)["push", default: 0]
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "一"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(.milliseconds(100))
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "二"))
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["push", default: 0] == pushes)
    a.time.advance(.milliseconds(100))
    #expect(try await eventually { try merchants(b.store) == ["一", "二", "晚饭"] })
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["push"] == pushes + 1)
}

@Test func aPushDroppedBeforeItsAckIsResentAfterReconnectingWithoutADuplicateRow() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    relay.withState { $0.dropBeforeAck = true }
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    let id = try #require(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).first?.id)
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(await eventually { await a.engine.connection != .online })
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
    #expect(await a.reconnect())
    #expect(try await eventually { try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty })
    let stored = relay.withState { $0.log[ledgerId.description.lowercased()]?.filter { $0.id == id } ?? [] }
    #expect(stored.count == 1)
    let seq = try await a.store.writer.read { try SyncAction.fetchOne($0, key: id)?.serverSeq }
    #expect(seq == stored.first?.seq)
    #expect(try merchants(b.store) == ["便利店", "晚饭"])
}

@Test func aPushTheRateLimitDroppedIsResentAfterTheHandshakeIsRedone() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    relay.withState { relay in
        relay.rateLimitedMessages = 1
        relay.anonymousRateLimits = true
    }
    let hellos = messages(relay)["hello", default: 0]
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(await eventually { a.time.naps.contains(.seconds(1)) })
    #expect(try merchants(b.store) == ["晚饭"])
    a.time.advance(.seconds(1))
    #expect(try await eventually { try merchants(b.store) == ["便利店", "晚饭"] })
    #expect(try await eventually { try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty })
    #expect(messages(relay)["hello"] == hellos + 1)
}

@Test func joinAndRestoreReturnOnlyAfterTheWholeCatchUp() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    for name in ["一", "二", "三", "四", "五"] { try phone.store.createExpense(draft(ledger.id, payer: me.id, merchant: name)) }
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    relay.withState { $0.socketPageSize = 1 }

    let friend = try await SyncDevice(relay)
    try await friend.engine.join(token: phone.client.createInvite(ledgerId: ledger.id, kind: .link).token)
    #expect(try merchants(friend.store).count == 5)

    let tablet = try await SyncDevice(relay)
    let (_, account) = try await tablet.signIn("alice")
    try await tablet.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)
    #expect(try merchants(tablet.store).count == 5)
}

@Test func anIdleForegroundSendsOneHelloAndNoPush() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let (other, _) = try phone.store.createLedger(name: "Other", currency: "JPY", myName: "innei")
    try phone.store.createExpense(draft(ledger.id, payer: me.id, merchant: "晚饭"))
    let (_, account) = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    try await settled(phone)
    let before = messages(relay)
    await phone.engine.refresh()
    try await phone.engine.restore(ledgerIds: [ledger.id, other.id], claimingFrom: account.deviceIds)
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay).filter { $0.value != before[$0.key] } == ["hello": before["hello", default: 0] + 1])
}

@Test func ownWritesDoNotCostAGapFetchWhenAPeerWritesNext() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    let neko = try b.store.claimAsNew(ledgerId: ledgerId, name: "neko")
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    let fetches = messages(relay)["fetch", default: 0]
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "mine"))
    try await a.engine.sync(ledgerId: ledgerId)
    try b.store.createExpense(draft(ledgerId, payer: neko.id, merchant: "theirs"))
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(a.store) == ["mine", "theirs", "晚饭"])
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["fetch", default: 0] == fetches)
}

private func lonePhone(_ relay: FakeRelay) async throws -> (SyncDevice, EntityID) {
    let phone = try await SyncDevice(relay)
    #expect(await eventually { await phone.engine.connection == .online })
    return (phone, try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei").0.id)
}

@Test func rateLimitedRegisterDuringShareIsResentAfterRehello() async throws {
    let relay = FakeRelay()
    let (phone, ledgerId) = try await lonePhone(relay)
    relay.withState { relay in
        relay.rateLimitedMessages = 1
        relay.anonymousRateLimits = true
    }
    let done = Mutex(false)
    let share = Task {
        try await phone.engine.share(ledgerId: ledgerId)
        done.withLock { $0 = true }
    }
    #expect(await eventually { phone.time.naps.contains(.seconds(1)) })
    phone.time.advance(.seconds(1))
    #expect(await eventually { done.withLock { $0 } })
    share.cancel()
    #expect(messages(relay)["register"] == 2)
    #expect(try phone.store.syncLedgers().first?.state == .active)
}

@Test func aLifecycleWaitTimesOutWhileUnrelatedFramesKeepArriving() async throws {
    let relay = FakeRelay()
    let (phone, ledgerId) = try await lonePhone(relay)
    relay.withState { $0.silentRegisters = true }
    let failure = Mutex<RelayError?>(nil)
    let share = Task {
        do { try await phone.engine.share(ledgerId: ledgerId) } catch { failure.withLock { $0 = error as? RelayError } }
    }
    defer { share.cancel() }
    #expect(await eventually { phone.time.naps.contains(SyncEngine.replyTimeout) })
    func unrelated() {
        relay.withState { $0.sockets.forEach { $0.deliver("location", ["ledgerId": EntityID().description, "deviceId": EntityID().description]) } }
    }
    unrelated()
    phone.time.advance(.seconds(30))
    unrelated()
    try await Task.sleep(for: .milliseconds(50))
    phone.time.advance(.seconds(31))
    #expect(await eventually { failure.withLock { $0 } == .offline })
}

@Test func aRegisterWaitEndsAsSoonAsTheEngineStops() async throws {
    let relay = FakeRelay()
    let (phone, ledgerId) = try await lonePhone(relay)
    relay.withState { $0.silentRegisters = true }
    let failure = Mutex<RelayError?>(nil)
    let share = Task {
        do { try await phone.engine.share(ledgerId: ledgerId) } catch { failure.withLock { $0 = error as? RelayError } }
    }
    defer { share.cancel() }
    #expect(await eventually { messages(relay)["register"] == 1 })
    phone.halt()
    #expect(await eventually { failure.withLock { $0 } == .offline })
}

@Test func ackedOwnWritesMoveTheCursorSoTheNextHelloGetsNothingBack() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, me) = try await sharedPair(relay)
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    try await a.engine.sync(ledgerId: ledgerId)
    let last = relay.withState { $0.lastSeq(ledgerId.description.lowercased()) }
    #expect(try a.store.syncLedgers().first { $0.ledgerId == ledgerId }?.cursor == last)
    relay.dropSockets()
    #expect(await a.reconnect())
    try await Task.sleep(for: .milliseconds(50))
    let device = a.store.actorId.description.lowercased()
    #expect(relay.withState { $0.sockets.first { $0.device == device }?.delivered["actions"] } == nil)
}

@Test func aFailedBatchIsRetriedAfterABackoffWithoutAnotherWrite() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    relay.withState { $0.failPushes = true }
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(await eventually { a.time.naps.contains(.seconds(1)) })
    relay.withState { $0.failPushes = false }
    let pushes = messages(relay)["push", default: 0]
    a.time.advance(.milliseconds(500))
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["push", default: 0] == pushes)
    a.time.advance(.milliseconds(500))
    #expect(try await eventually { try merchants(b.store) == ["便利店", "晚饭"] })
}

@Test func anUnsendablePayloadIsRejectedLocallyAndABadMessageDoesNotBlockTheOutbox() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    let broken = SyncAction(id: HLC(physicalMs: Int64(Date().timeIntervalSince1970 * 1000), counter: 0, deviceId: a.store.actorId).id, ledgerId: ledgerId,
                            entity: .expense, entityId: EntityID(), payload: "[1]", actorId: a.store.actorId, serverSeq: nil)
    try await a.store.writer.write { try broken.insert($0) }
    relay.withState { $0.badMessagePushes = 1 }
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(await eventually { a.time.naps.contains(.seconds(1)) })
    #expect(try a.store.rejectedActionCount() == 1)
    a.time.advance(.seconds(1))
    #expect(try await eventually { try merchants(b.store) == ["便利店", "晚饭"] })
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
}

@Test func anActionOverTheServerPayloadLimitIsRejectedWithoutBeingSent() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    let entityId = EntityID()
    let padding = String(repeating: "x", count: 260 * 1024)
    let huge = SyncAction(id: HLC(physicalMs: Int64(Date().timeIntervalSince1970 * 1000), counter: 0, deviceId: a.store.actorId).id, ledgerId: ledgerId,
                          entity: .participant, entityId: entityId, payload: #"{"participant":[{"id":"\#(entityId)","ledgerId":"\#(ledgerId)","name":"\#(padding)"}]}"#,
                          actorId: a.store.actorId, serverSeq: nil)
    try await a.store.writer.write { try huge.insert($0) }
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(try await eventually { try merchants(b.store) == ["便利店", "晚饭"] })
    #expect(try a.store.rejectedActionCount() == 1)
    #expect(relay.withState { $0.log[ledgerId.description.lowercased()]?.contains { $0.id == huge.id } } == false)
}

@Test func aRehelloAnsweringUnknownMidRestoreStillRegistersTheLedger() async throws {
    let relay = FakeRelay()
    let (phone, _) = try await lonePhone(relay)
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    let ledgerId = try phone.store.createLedger(name: "日常", currency: "CNY", myName: "innei").0.id
    relay.withState { relay in
        relay.rateLimitedMessages = 1
        relay.anonymousRateLimits = true
    }
    let failure = Mutex<String?>(nil)
    let done = Mutex(false)
    let restore = Task {
        do {
            try await phone.engine.restore(ledgerIds: [ledgerId], claimingFrom: [])
            done.withLock { $0 = true }
        } catch { failure.withLock { $0 = "\(error)" } }
    }
    defer { restore.cancel() }
    #expect(await eventually { phone.time.naps.contains(.seconds(1)) })
    phone.time.advance(.seconds(1))
    #expect(await eventually { done.withLock { $0 } || failure.withLock { $0 } != nil })
    #expect(failure.withLock { $0 } == nil)
    #expect(try phone.store.syncLedgers().first { $0.ledgerId == ledgerId }?.generation != nil)
    #expect(messages(relay)["register", default: 0] >= 2)
}

@Test func aLedgerTheServerKeepsRefusingStopsBeingPushed() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    let device = a.store.actorId.description.lowercased()
    relay.withState { $0.members[ledgerId.description.lowercased()]?[device] = nil }
    let pushes = messages(relay)["push", default: 0]
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    for _ in 0..<15 {
        a.time.advance(SyncEngine.outboxWindow)
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(messages(relay)["push", default: 0] - pushes == 1)
    #expect(messages(relay)["register", default: 0] >= 1)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
}

@Test func pendingWritesGoUpOnceAHandshakeUnknownLedgerIsRegisteredAgain() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    relay.dropSockets()
    #expect(await eventually { await a.engine.connection == .disconnected })
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    a.time.advance(SyncEngine.outboxWindow)
    try await Task.sleep(for: .milliseconds(50))
    relay.eraseReplica(ledgerId)
    let pushes = messages(relay)["push", default: 0]
    let registers = messages(relay)["register", default: 0]
    #expect(await a.reconnect())
    #expect(try await eventually {
        a.time.advance(SyncEngine.outboxWindow)
        return try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty
    })
    #expect(messages(relay)["register"] == registers + 1)
    #expect(messages(relay)["push", default: 0] > pushes)
    #expect(relay.withState { $0.log[ledgerId.description.lowercased()]?.isEmpty == false })
}
