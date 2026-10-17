import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private struct Fixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store: LedgerStore
    var archives = 0

    init() throws {
        store = try LedgerStore.onDisk(at: root.appendingPathComponent("live/ledger.sqlite"), actorId: EntityID())
    }

    mutating func encode() throws -> EncodedSnapshot {
        archives += 1
        let package = root.appendingPathComponent("package-\(archives)")
        _ = try store.makeBackup(at: package, deviceId: UUID(), deviceName: "Test iPhone", appVersion: "1", accountId: "alice")
        return try BackupFiles.encode(package: package, into: root.appendingPathComponent("encoded-\(archives)"))
    }

    var files: URL { root.appendingPathComponent("files") }
}

private func tableRows(_ database: URL) throws -> [String: [String]] {
    let queue = try DatabaseQueue(path: database.path)
    defer { try? queue.close() }
    return try queue.read { db in
        var result: [String: [String]] = [:]
        for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name") {
            result[table] = try Row.fetchAll(db, sql: "SELECT rowid AS _rowid, * FROM \"\(table)\"").map { "\($0)" }.sorted()
        }
        return result
    }
}

private func draft(ledger: EntityID, payer: EntityID, merchant: String, on day: String) throws -> ExpenseDraft {
    let date = try #require(ISO8601DateFormatter().date(from: "\(day)T12:00:00Z"))
    return ExpenseDraft(
        ledgerId: ledger, merchant: merchant, occurredAt: date, currency: "JPY",
        lines: [LineDraft(name: merchant, amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
        payments: [PaymentDraft(payer, amountMinor: 1200)]
    )
}

private func expense(_ store: LedgerStore, ledger: EntityID, payer: EntityID, merchant: String, on day: String) throws -> Expense {
    try store.createExpense(draft(ledger: ledger, payer: payer, merchant: merchant, on: day))
}

@Test func rebuiltPackageHasTheSameRowsAndRestores() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let store = fixture.store
    let (ledger, me) = try store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    _ = try expense(store, ledger: ledger.id, payer: me.id, merchant: "Ramen", on: "2026-09-03")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: [ReceiptPage(original: Data([1, 2, 3]), image: Data([4, 5]))])
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Keep this", images: [AgentImage(mimeType: "image/jpeg", data: Data([7, 8]))])

    let encoded = try fixture.encode()
    try BackupFiles.write(encoded, to: fixture.files)
    let rebuilt = fixture.root.appendingPathComponent("rebuilt")
    _ = try BackupFiles.rebuild(encoded.snapshot, from: fixture.files, to: rebuilt)

    #expect(try tableRows(rebuilt.appendingPathComponent("ledger.sqlite")) == tableRows(fixture.root.appendingPathComponent("package-1/ledger.sqlite")))
    let actor = EntityID()
    let restored = fixture.root.appendingPathComponent("restored")
    _ = try BackupArchive.prepareRestore(from: rebuilt, to: restored, accountId: "alice", actorId: actor)
    let copy = try LedgerStore.onDisk(at: restored.appendingPathComponent("ledger.sqlite"), actorId: actor)
    #expect(try copy.receiptImage(id: receipt.id) == Data([1, 2, 3]))
    #expect(try copy.messagePhotos(messageId: run.run.userMessageId).first?.data == Data([7, 8]))
}

@Test func unchangedDataEncodesToTheSameFiles() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let (ledger, me) = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    _ = try expense(fixture.store, ledger: ledger.id, payer: me.id, merchant: "Ramen", on: "2026-09-03")
    let first = try fixture.encode()
    let second = try fixture.encode()
    #expect(Set(first.files.keys) == Set(second.files.keys))
    #expect(first.snapshot.segments == second.snapshot.segments)
    #expect(first.snapshot.media == second.snapshot.media)
}

@Test func editingOneExpenseLeavesOtherMonthsUntouched() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    let store = fixture.store
    let (ledger, me) = try store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    _ = try expense(store, ledger: ledger.id, payer: me.id, merchant: "September", on: "2026-09-03")
    let october = try expense(store, ledger: ledger.id, payer: me.id, merchant: "October", on: "2026-10-03")
    let before = try fixture.encode()
    _ = try store.updateExpense(id: october.id, draft(ledger: ledger.id, payer: me.id, merchant: "October dinner", on: "2026-10-03"), expectedVersion: october.version)
    let after = try fixture.encode()

    let changed = Set(after.snapshot.segments.map(\.path)).subtracting(before.snapshot.segments.map(\.path))
    let changedKeys = Set(after.snapshot.segments.filter { changed.contains($0.path) }.map { "\($0.table) \($0.key)" })
    #expect(changedKeys.contains("expense \(ledger.id.description)/2026-10"))
    #expect(!changedKeys.contains { $0.contains("2026-09") })
    let septemberExpense = before.snapshot.segments.first { $0.table == "expense" && $0.key.hasSuffix("2026-09") }
    #expect(septemberExpense != nil && after.snapshot.segments.contains(septemberExpense!))
}

@Test func rebuildRefusesMigrationsThisAppDoesNotKnow() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    _ = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    var encoded = try fixture.encode()
    try BackupFiles.write(encoded, to: fixture.files)
    encoded.snapshot.migrations.append("zz-from-the-future-v1")
    let error = #expect(throws: BackupError.self) {
        try BackupFiles.rebuild(encoded.snapshot, from: fixture.files, to: fixture.root.appendingPathComponent("rebuilt"))
    }
    #expect(error?.errorCode == BackupError.unsupported.errorCode)
}

@Test func rebuildRefusesAModifiedSegment() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    _ = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    let encoded = try fixture.encode()
    try BackupFiles.write(encoded, to: fixture.files)
    let segment = try #require(encoded.snapshot.segments.first { $0.table == "ledger" })
    try Data("{}".utf8).write(to: fixture.files.appendingPathComponent(segment.path))
    let error = #expect(throws: BackupError.self) {
        try BackupFiles.rebuild(encoded.snapshot, from: fixture.files, to: fixture.root.appendingPathComponent("rebuilt"))
    }
    #expect(error?.errorCode == BackupError.invalid(.fileDigest).errorCode)
}

@Test func writingOverADifferentFileAtTheSamePathFails() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    _ = try fixture.store.createLedger(name: "Trip", currency: "JPY", myName: "Alice")
    let encoded = try fixture.encode()
    try BackupFiles.write(encoded, to: fixture.files)
    try BackupFiles.write(encoded, to: fixture.files)
    let segment = try #require(encoded.snapshot.segments.first)
    try Data("changed".utf8).write(to: fixture.files.appendingPathComponent(segment.path))
    let error = #expect(throws: BackupError.self) { try BackupFiles.write(encoded, to: fixture.files) }
    #expect(error?.errorCode == BackupError.invalid(.fileDigest).errorCode)
}

@Test func largeTablesSplitIntoStableBucketsThatStillRebuild() throws {
    var fixture = try Fixture()
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    try fixture.store.writer.write { db in
        for index in 0..<2_500 {
            try db.execute(sql: "INSERT INTO profile (actorId, displayName, updatedAt) VALUES (?, ?, ?)", arguments: [index + 1, "Person \(index)", Date(timeIntervalSince1970: 0)])
        }
    }
    let before = try fixture.encode()
    let profiles = before.snapshot.segments.filter { $0.table == "profile" }
    #expect(profiles.count > 1)
    #expect(profiles.allSatisfy { $0.key.hasPrefix("all/p") })
    try fixture.store.writer.write { try $0.execute(sql: "UPDATE profile SET displayName = 'Renamed' WHERE actorId = 7") }
    let after = try fixture.encode()
    let changed = Set(after.snapshot.segments.filter { $0.table == "profile" }.map(\.path)).subtracting(profiles.map(\.path))
    #expect(changed.count == 1)
    try BackupFiles.write(after, to: fixture.files)
    let rebuilt = fixture.root.appendingPathComponent("rebuilt")
    _ = try BackupFiles.rebuild(after.snapshot, from: fixture.files, to: rebuilt)
    #expect(try tableRows(rebuilt.appendingPathComponent("ledger.sqlite")) == tableRows(fixture.root.appendingPathComponent("package-2/ledger.sqlite")))
}
