import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func syncSchemaAllowsSameProviderPlaceTwice() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try store.writer.write { db in
        for _ in 0..<2 {
            try Place(id: EntityID(), ledgerId: ledger.id, name: "Lawson", latitude: 26, longitude: 127, provider: "apple", providerId: "p1",
                      createdAt: Date(), updatedAt: Date()).insert(db)
        }
    }
    let tables = try store.writer.read { db in try ["action", "syncClock"].map { try db.tableExists($0) } }
    #expect(tables == [true, true])
}

@Test func replicaBuiltFromActionsMatchesEveryLocalWrite() throws {
    let store = try LedgerStore.inMemory()
    try exerciseEveryWrite(store)
    #expect(try syncState(replica(of: store)) == syncState(store))
}

@Test func oneTransactionEmitsOneActionPerTouchedRecord() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    try store.appendProposal(conversationId: conversation.id, payload: #"{"merchant":"布丁","amount":"1800","currency":"JPY","payer":"innei"}"#)
    let proposal = try #require(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchOne($0) })
    let expense = try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: Candidate(name: "Blue Seal", latitude: 26, longitude: 127))
    let forExpense = try actions(store).filter { $0.entityId == expense.id }
    #expect(forExpense.count == 1)
    #expect(forExpense.first?.entity == .expense && forExpense.first?.serverSeq == nil)
}

private func twoDevices() throws -> (LedgerStore, LedgerStore, EntityID) {
    let a = try LedgerStore.inMemory()
    let (ledger, _) = try a.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let b = try replica(of: a)
    return (a, b, ledger.id)
}

private func sendNew(from source: LedgerStore, to target: LedgerStore) throws {
    let known = Set(try actions(target).map(\.id))
    #expect(try target.applyRemote(delivered(try actions(source).filter { !known.contains($0.id) })).isEmpty)
}

@Test func laterActionWinsRegardlessOfArrivalOrder() throws {
    let (a, b, ledgerId) = try twoDevices()
    let participant = try a.addParticipant(ledgerId: ledgerId, name: "neko")
    try sendNew(from: a, to: b)
    try a.writer.write { try $0.execute(sql: "UPDATE participant SET name = 'A' WHERE id = ?", arguments: [participant.id.description]) }
    _ = try a.syncWrite { try SyncLog.touch($0, .participant, participant.id) }
    try b.writer.write { try $0.execute(sql: "UPDATE participant SET name = 'B' WHERE id = ?", arguments: [participant.id.description]) }
    _ = try b.syncWrite { try SyncLog.touch($0, .participant, participant.id) }

    let lastA = try #require(try actions(a).last { $0.entityId == participant.id })
    let lastB = try #require(try actions(b).last { $0.entityId == participant.id })
    let winner = lastA.id > lastB.id ? "A" : "B"

    try sendNew(from: a, to: b)
    try sendNew(from: b, to: a)
    let names = try [a, b].map { store in try store.writer.read { try Participant.fetchOne($0, key: participant.id.description)?.name } }
    #expect(names == [winner, winner])
}

@Test func duplicateDeliveryIsIgnored() throws {
    let (a, b, ledgerId) = try twoDevices()
    try a.addParticipant(ledgerId: ledgerId, name: "neko")
    let batch = delivered(try actions(a))
    #expect(try b.applyRemote(batch).isEmpty)
    #expect(try b.applyRemote(batch).isEmpty)
    #expect(try actions(b).count == batch.count)
    #expect(try syncState(b) == syncState(a))
}

@Test func actionReferencingMissingRowIsDeferredThenApplies() throws {
    let (a, b, ledgerId) = try twoDevices()
    let neko = try a.addParticipant(ledgerId: ledgerId, name: "neko")
    try a.recordTransfer(ledgerId: ledgerId, from: neko.id, to: try a.participants(ledgerId: ledgerId)[0].id, amount: Money(minor: 500, currency: "JPY"))
    let known = Set(try actions(b).map(\.id))
    let fresh = delivered(try actions(a).filter { !known.contains($0.id) })
    let deferred = try b.applyRemote(fresh.reversed())
    #expect(deferred.map(\.entity) == [.participant] || deferred.map(\.entity) == [.transfer])
    #expect(try b.applyRemote(deferred).isEmpty)
    #expect(try syncState(b) == syncState(a))
}

@Test func actionTargetingAnotherLedgersRowIsDropped() throws {
    let (a, b, ledgerId) = try twoDevices()
    let (other, _) = try a.createLedger(name: "聚餐", currency: "CNY", myName: "innei")
    let victim = try a.addParticipant(ledgerId: other.id, name: "momo")
    try sendNew(from: a, to: b)
    var forged = try #require(try actions(a).last { $0.entityId == victim.id })
    forged.id = HLC(physicalMs: Int64(Date().timeIntervalSince1970 * 1000) + 60_000, counter: 0, deviceId: EntityID()).id
    forged.ledgerId = ledgerId
    forged.payload = forged.payload.replacingOccurrences(of: other.id.description, with: ledgerId.description)
        .replacingOccurrences(of: "momo", with: "pwned")
    #expect(try b.applyRemote(delivered([forged])).isEmpty)
    #expect(try b.writer.read { try Participant.fetchOne($0, key: victim.id.description)?.name } == "momo")
    #expect(try actions(b).contains { $0.id == forged.id } == false)
}

@Test func remoteExpenseRebuildsBalancesAndDeletionClearsThem() throws {
    let (a, b, ledgerId) = try twoDevices()
    let me = try a.participants(ledgerId: ledgerId)[0]
    let neko = try a.addParticipant(ledgerId: ledgerId, name: "neko")
    let expense = try a.createExpense(ExpenseDraft(ledgerId: ledgerId, merchant: "晚饭", occurredAt: Date(), currency: "JPY",
                                                   lines: [LineDraft(name: "x", amountMinor: 3001, consumers: [ConsumerDraft(me.id), ConsumerDraft(neko.id)])],
                                                   payments: [PaymentDraft(me.id, amountMinor: 3001)]))
    try sendNew(from: a, to: b)
    #expect(try syncState(b)["balances"]?.count == 2)
    try a.deleteExpense(id: expense.id)
    try sendNew(from: a, to: b)
    #expect(try syncState(b)["balances"] == [])
    #expect(try syncState(b) == syncState(a))
}

@Test func reopeningBackfillsActionsForRowsWrittenBeforeSync() throws {
    let queue = try DatabaseQueue()
    let actor = EntityID()
    let store = try LedgerStore(writer: queue, actorId: actor)
    try exerciseEveryWrite(store)
    try queue.write { try $0.execute(sql: "DELETE FROM action") }

    let reopened = try LedgerStore(writer: queue, actorId: actor)
    #expect(try syncState(replica(of: reopened)) == syncState(reopened))
    let count = try actions(reopened).count
    _ = try LedgerStore(writer: queue, actorId: actor)
    #expect(try actions(reopened).count == count)
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func deliver(_ list: [SyncAction], to store: LedgerStore) throws {
    var pending = list
    while !pending.isEmpty {
        let deferred = try store.applyRemote(pending)
        guard deferred.count < pending.count else { throw ReplicaError.unapplied(deferred.map(\.entity)) }
        pending = deferred
    }
}

@Test(arguments: [1, 2, 3, 4, 5] as [UInt64])
func concurrentEditsConvergeUnderAnyDeliveryOrderAndClockSkew(seed: UInt64) throws {
    var rng = SeededGenerator(state: seed)
    let a = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(600) })
    let ledgerId = try exerciseEveryWrite(a)
    let b = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(-600) })
    try deliver(delivered(try actions(a)), to: b)
    let shared = Set(try actions(a).map(\.id))

    let dinner = try #require(try a.writer.read {
        try Expense.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchOne($0)
    })
    let editable = try a.editableExpense(id: dinner.id)
    var draft = editable.draft
    draft.merchant = "A 改"
    try a.updateExpense(id: dinner.id, draft, expectedVersion: editable.version)
    try b.deleteExpense(id: dinner.id)
    let people = try a.participants(ledgerId: ledgerId)
    try a.recordTransfer(ledgerId: ledgerId, from: people[0].id, to: people[1].id, amount: Money(minor: 700, currency: "JPY"))
    let late = try b.addParticipant(ledgerId: ledgerId, name: "late")
    try b.createExpense(ExpenseDraft(ledgerId: ledgerId, merchant: "冰淇淋", occurredAt: Date(), currency: "JPY",
                                     lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(late.id), ConsumerDraft(people[0].id)])],
                                     payments: [PaymentDraft(late.id, amountMinor: 1200)]))
    try b.setRates(ledgerId: ledgerId, ["JPY": Decimal(string: "0.0068")!], source: .manual)
    try a.archiveLedger(id: ledgerId)

    let fromA = try actions(a).filter { !shared.contains($0.id) }
    let fromB = try actions(b).filter { !shared.contains($0.id) }
    try deliver(delivered((fromB + fromB).shuffled(using: &rng)), to: a)
    try deliver(delivered((fromA + fromA.prefix(2)).shuffled(using: &rng)), to: b)
    #expect(try syncState(a) == syncState(b))

    let c = try LedgerStore.inMemory()
    try deliver(delivered(try actions(a).shuffled(using: &rng)), to: c)
    #expect(try syncState(c) == syncState(a))
}

@Test func editMadeAfterSeeingRemoteWinsEvenWithSlowClock() throws {
    let a = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(600) })
    let (ledger, _) = try a.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let b = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(-600) })
    try deliver(delivered(try actions(a)), to: b)

    try b.archiveLedger(id: ledger.id)
    try deliver(delivered(try actions(b).filter { $0.serverSeq == nil }), to: a)
    let archived = try [a, b].map { store in try store.writer.read { try Ledger.fetchOne($0, key: ledger.id.description)?.archivedAt != nil } }
    #expect(archived == [true, true])
}

@Test func undecodableActionIsDroppedWithoutBlockingTheBatch() throws {
    let (a, b, ledgerId) = try twoDevices()
    let me = try a.participants(ledgerId: ledgerId)[0]
    let expense = try a.createExpense(ExpenseDraft(ledgerId: ledgerId, merchant: "未来", occurredAt: Date(), currency: "JPY",
                                                   lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
                                                   payments: [PaymentDraft(me.id, amountMinor: 100)]))
    let neko = try a.addParticipant(ledgerId: ledgerId, name: "neko")
    let known = Set(try actions(b).map(\.id))
    var fresh = try actions(a).filter { !known.contains($0.id) }
    let index = try #require(fresh.firstIndex { $0.entity == .expense })
    fresh[index].payload = fresh[index].payload.replacingOccurrences(of: #""source":"manual""#, with: #""source":"hologram""#)
    #expect(try b.applyRemote(delivered(fresh)).isEmpty)
    #expect(try b.writer.read { try Expense.fetchOne($0, key: expense.id.description) } == nil)
    #expect(try b.writer.read { try Participant.fetchOne($0, key: neko.id.description) } != nil)
}

@Test func actionFromFarFutureIsDeferredAndDoesNotMoveTheClock() throws {
    let (a, b, ledgerId) = try twoDevices()
    try a.addParticipant(ledgerId: ledgerId, name: "neko")
    var future = try #require(try actions(a).last)
    future.id = HLC(physicalMs: 9_999_999_999_999, counter: 0, deviceId: a.actorId).id
    #expect(try b.applyRemote(delivered([future])).map(\.id) == [future.id])
    try b.addParticipant(ledgerId: ledgerId, name: "momo")
    let local = try #require(try actions(b).last { $0.serverSeq == nil })
    #expect(try #require(HLC(local.id)).physicalMs < 9_999_999_999_999)
}

@Test func aPeersRateNoLongerRewritesTheLedgerRow() throws {
    let a = try LedgerStore.inMemory()
    let (ledger, _) = try a.createLedger(name: "冲绳", currency: "JPY", settlementCurrency: "CNY", myName: "innei")
    let b = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(600) })
    try deliver(delivered(try actions(a)), to: b)
    let shared = Set(try actions(a).map(\.id))
    try a.setLedgerDates(id: ledger.id, startsOn: "2026-12-01", endsOn: "2026-12-05")
    try b.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.047")!], source: .manual)
    let fromA = try actions(a).filter { !shared.contains($0.id) }
    let fromB = try actions(b).filter { !shared.contains($0.id) }
    #expect(fromB.map(\.entity) == [.exchangeRate])
    try deliver(delivered(fromB), to: a)
    try deliver(delivered(fromA), to: b)
    let views = try [a, b].map { store in
        try store.writer.read { db in
            (try Ledger.fetchOne(db, key: ledger.id.description)!.startsOn, try LedgerStore.fetchRates(db, ledgerId: ledger.id).map(\.currency))
        }
    }
    #expect(views.map(\.0) == ["2026-12-01", "2026-12-01"])
    #expect(views.map(\.1) == [["JPY"], ["JPY"]])
}

@Test func aRateWrittenAgainstAnOldSettlementCurrencyStopsCounting() throws {
    let a = try LedgerStore.inMemory()
    let (ledger, _) = try a.createLedger(name: "冲绳", currency: "JPY", settlementCurrency: "CNY", myName: "innei")
    let b = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(600) })
    try deliver(delivered(try actions(a)), to: b)
    let shared = Set(try actions(a).map(\.id))
    try a.setSettlementCurrency(ledgerId: ledger.id, currency: "USD")
    try b.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.047")!], source: .manual)
    try deliver(delivered(try actions(b).filter { !shared.contains($0.id) }), to: a)
    try deliver(delivered(try actions(a).filter { !shared.contains($0.id) && $0.entity == .ledger }), to: b)
    for store in [a, b] {
        let (currency, rates) = try store.writer.read { db in
            (try Ledger.fetchOne(db, key: ledger.id.description)!.settlementCurrency, try LedgerStore.fetchRates(db, ledgerId: ledger.id))
        }
        #expect(currency == "USD")
        #expect(rates.isEmpty)
    }
}

@Test func twoDevicesAddingTheSameRateReadAsTheNewestOne() throws {
    let a = try LedgerStore.inMemory()
    let (ledger, _) = try a.createLedger(name: "冲绳", currency: "JPY", settlementCurrency: "CNY", myName: "innei")
    let b = try LedgerStore.inMemory(clock: { Date().addingTimeInterval(600) })
    try deliver(delivered(try actions(a)), to: b)
    let shared = Set(try actions(a).map(\.id))
    try a.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.040")!], source: .manual)
    try b.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.050")!], source: .manual)
    try deliver(delivered(try actions(b).filter { !shared.contains($0.id) }), to: a)
    let rates = try a.writer.read { try LedgerStore.fetchRates($0, ledgerId: ledger.id) }
    #expect(rates.map(\.rate) == [Decimal(string: "0.050")!])
}

@Test func everyEntityIDColumnStoresIntegers() throws {
    let store = try LedgerStore.inMemory()
    try exerciseEveryWrite(store)
    let textIds = try store.writer.read { db in
        try String.fetchAll(db, sql: """
            SELECT 'ledger.id' FROM ledger WHERE typeof(id) != 'integer'
            UNION ALL SELECT 'expense.ledgerId' FROM expense WHERE typeof(ledgerId) != 'integer'
            UNION ALL SELECT 'expense.placeId' FROM expense WHERE placeId IS NOT NULL AND typeof(placeId) != 'integer'
            UNION ALL SELECT 'member.actorId' FROM member WHERE typeof(actorId) != 'integer'
            UNION ALL SELECT 'lineConsumer.participantId' FROM lineConsumer WHERE typeof(participantId) != 'integer'
            UNION ALL SELECT 'receipt.expenseId' FROM receipt WHERE expenseId IS NOT NULL AND typeof(expenseId) != 'integer'
            UNION ALL SELECT 'message.id' FROM message WHERE typeof(id) != 'integer'
            UNION ALL SELECT 'action.entityId' FROM action WHERE typeof(entityId) != 'integer'
            UNION ALL SELECT 'action.actorId' FROM action WHERE typeof(actorId) != 'integer'
            """)
    }
    #expect(textIds.isEmpty)
}

@Test func expenseLineWithANonIntegerIdIsDroppedWithoutStallingTheBatch() throws {
    let a = try LedgerStore.inMemory()
    let (ledger, me) = try a.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let expense = try a.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "坏数据", occurredAt: Date(), currency: "JPY",
                                                   lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
                                                   payments: [PaymentDraft(me.id, amountMinor: 100)]))
    let neko = try a.addParticipant(ledgerId: ledger.id, name: "neko")
    var batch = try actions(a)
    let index = try #require(batch.firstIndex { $0.entity == .expense })
    var tables = try #require(try JSONSerialization.jsonObject(with: Data(batch[index].payload.utf8)) as? [String: [[String: Any]]])
    var stray = try #require(tables["expenseLine"]?.first)
    stray["id"] = "not-a-number"
    tables["expenseLine"]?.append(stray)
    batch[index].payload = String(decoding: try JSONSerialization.data(withJSONObject: tables, options: [.sortedKeys]), as: UTF8.self)
    let b = try LedgerStore.inMemory()
    #expect(try b.applyRemote(delivered(batch)).isEmpty)
    #expect(try b.writer.read { try Expense.fetchOne($0, key: expense.id) } == nil)
    #expect(try b.writer.read { try Participant.fetchOne($0, key: neko.id) } != nil)
}
