import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func migratedSnapshot() throws -> (store: LedgerStore, ledger: EntityID, participant: EntityID) {
    let queue = try DatabaseQueue()
    let actor = EntityID(), ledger = EntityID(), participant = EntityID(), expense = EntityID(), receipt = EntityID()
    try Migrations.migrator(attachmentDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        .migrate(queue, upTo: "entity-id-v1")
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO ledger (id, name, type, defaultCurrency, createdAt, updatedAt, version, createdBy, updatedBy)
            VALUES (?, 'Kyoto', 'trip', 'JPY', ?, ?, 1, ?, ?)
            """, arguments: [ledger, Date(), Date(), actor, actor])
        try db.execute(sql: """
            INSERT INTO participant (id, ledgerId, name, createdAt, updatedAt, version, createdBy, updatedBy)
            VALUES (?, ?, 'Alice', ?, ?, 1, ?, ?)
            """, arguments: [participant, ledger, Date(), Date(), actor, actor])
        try db.execute(sql: """
            INSERT INTO expense (id, ledgerId, merchant, occurredAt, timeZone, currency, source, createdAt, updatedAt, version, createdBy, updatedBy)
            VALUES (?, ?, 'Cafe', ?, 'Asia/Tokyo', 'JPY', 'manual', ?, ?, 1, ?, ?)
            """, arguments: [expense, ledger, Date(), Date(), Date(), actor, actor])
        try db.execute(sql: "INSERT INTO receipt (id, ledgerId, createdAt) VALUES (?, ?, ?)", arguments: [receipt, ledger, Date()])
        for (entity, id) in [(SyncEntity.ledger, ledger), (.participant, participant), (.expense, expense), (.receipt, receipt)] {
            try SyncLog.touch(db, entity, id)
        }
        try SyncLog.flush(db, actorId: actor, now: Date())
    }
    return (try LedgerStore(writer: queue, actorId: actor), ledger, participant)
}

@Test func schemaMigrationsKeepHomeLedgerAndReceiptDependenciesReadable() throws {
    let (store, ledger, _) = try migratedSnapshot()
    let before = try store.pendingActions(ledgerId: ledger, limit: 100)
    for method in ["activeLedgers", "ledger", "ledgerFacts"] {
        let args = method == "activeLedgers" ? [] : [ledger.description]
        let read = try store.cloudLedgerRead(method: method, arguments: JSONEncoder().encode(args))
        #expect(read.requirements.first?.actionIds == before.map(\.id))
    }
    let after = try store.pendingActions(ledgerId: ledger, limit: 100)
    #expect(after == before) // Reading must not re-author immutable history or manufacture writes.
    _ = try store.createLedger(name: "Hokkaido", currency: "JPY", myName: "Alice")
    #expect(try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8)).requirements.count == 2)
}

@Test func schemaDefaultsDoNotHideAnUnloggedGuestChange() throws {
    let (store, ledger, participant) = try migratedSnapshot()
    try store.writer.write { db in
        try db.execute(sql: "UPDATE participant SET isGuest = 1 WHERE id = ?", arguments: [participant])
    }
    #expect(throws: SyncError.self) {
        try store.cloudLedgerRead(method: "ledgerFacts", arguments: JSONEncoder().encode([ledger.description]))
    }
}

@Test func rejectedSnapshotsFailLocallyUntilSupersededByACorrection() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let action = try #require(try store.pendingActions(ledgerId: ledger.id, limit: 100).first { $0.entity == .ledger })
    try store.markRejected(action.id)
    #expect(throws: SyncError.self) {
        try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8))
    }
    try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo")
    let read = try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8))
    #expect(read.requirements.first?.actionIds.contains(action.id) == false)
}

@Test func fullRemoteSnapshotsResetOmittedFieldsToTheirStoredDefaults() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    try store.syncWrite { db in
        try db.execute(sql: "UPDATE participant SET isGuest = 1, avatar = 'old-avatar' WHERE id = ?", arguments: [me.id])
        try SyncLog.touch(db, .participant, me.id)
    }
    var action = try #require(try store.pendingActions(ledgerId: ledger.id, limit: 100).last { $0.entity == .participant })
    var payload = try #require(try JSONSerialization.jsonObject(with: Data(action.payload.utf8)) as? [String: [[String: Any]]])
    payload["participant"]?[0].removeValue(forKey: "isGuest")
    payload["participant"]?[0].removeValue(forKey: "avatar")
    action.payload = try HarnessJSON.encode(payload)
    action.id = HLC(physicalMs: Int64(Date().timeIntervalSince1970 * 1000) + 1000, counter: 0, deviceId: EntityID()).id
    #expect(try store.applyRemote([action]).isEmpty)
    let received = try store.writer.read { try #require(try Participant.fetchOne($0, key: me.id)) }
    #expect(!received.isGuest)
    #expect(received.avatar == nil)
    _ = try store.cloudLedgerRead(method: "ledgerFacts", arguments: JSONEncoder().encode([ledger.id.description]))
}

@Test func removedAndDiscardedLedgersDoNotBlockAnUnrelatedHomeChat() throws {
    let store = try LedgerStore.inMemory()
    let (removed, _) = try store.createLedger(name: "Old shared trip", currency: "JPY", myName: "Alice")
    let (active, _) = try store.createLedger(name: "New trip", currency: "JPY", myName: "Alice")
    try store.markShared(ledgerId: removed.id)
    try store.setSyncState(ledgerId: removed.id, .removed)
    for discarded in [false, true] {
        if discarded { try store.discardLocalCopy(ledgerId: removed.id) }
        let read = try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8))
        #expect(read.requirements.map(\.ledgerId) == [active.id.description])
        #expect(!String(decoding: read.value, as: UTF8.self).contains("Old shared trip"))
        #expect(throws: SyncWriteError.ledgerReadOnly) {
            try store.cloudLedgerRead(method: "ledgerFacts", arguments: JSONEncoder().encode([removed.id.description]))
        }
    }
}

@Test(arguments: [false, true]) func deletedAndArchivedLedgersStillSupplyTheirTombstones(archived: Bool) throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Old trip", currency: "JPY", myName: "Alice")
    if archived { try store.archiveLedger(id: ledger.id) }
    else { try store.deleteLedger(id: ledger.id) }
    let read = try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8))
    #expect(String(decoding: read.value, as: UTF8.self) == "[]")
    #expect(read.requirements.map(\.ledgerId) == [ledger.id.description])
    #expect(read.requirements.first?.actionIds.isEmpty == false)
}

@Test func imageSnapshotMigrationDeletesDependentRequestsAndPreservesTextSessions() throws {
    let db = try DatabaseQueue()
    try Migrations.migrator(attachmentDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        .migrate(db, upTo: "billing-access-v1")
    try db.write { db in
        try db.execute(sql: """
            INSERT INTO conversation (id, scope, source, createdAt, updatedAt) VALUES (1, 'home', 'local', 0, 0);
            INSERT INTO message (id, conversationId, role, text, status, createdAt, updatedAt) VALUES (2, 1, 'user', 'Hello', 'complete', 0, 0);
            INSERT INTO agentRun (id, conversationId, userMessageId, status, createdAt, updatedAt) VALUES (3, 1, 2, 'complete', 0, 0);
            INSERT INTO contextSession (id, conversationId, configurationKey, systemPrompt, createdAt) VALUES (4, 1, 'test', '', 0), (5, 1, 'test', '', 0);
            INSERT INTO contextRequest (sessionId, runId, boundary, snapshot, contributions, createdAt) VALUES
              (4, 3, 'input', '{"type":"image"}', '[]', 0),
              (4, 3, 'afterTools:1', '{"type":"text"}', '[]', 0),
              (5, 3, 'afterTools:2', '{"type":"text"}', '[]', 0);
            """)
    }
    _ = try LedgerStore(writer: db, actorId: EntityID())
    try db.read { (db: Database) throws -> Void in
        #expect(try Int.fetchAll(db, sql: "SELECT id FROM contextSession") == [5])
        #expect(try Int.fetchAll(db, sql: "SELECT sessionId FROM contextRequest") == [5])
        #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM message") == 1)
    }
}
