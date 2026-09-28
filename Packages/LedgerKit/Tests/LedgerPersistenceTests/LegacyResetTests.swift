import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func openingALegacyDatabaseWipesItAndItsReceipts() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory.appendingPathComponent("Receipts/old"), withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("ledger.sqlite")
    let legacy = try DatabaseQueue(path: url.path)
    try legacy.write { db in
        try db.execute(sql: """
            CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
            INSERT INTO grdb_migrations VALUES ('v1'), ('v16');
            CREATE TABLE ledger (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL);
            INSERT INTO ledger VALUES ('8D6A3F5E-0B1C-4A7E-9D2F-1E2D3C4B5A69', 'old');
            """)
    }
    try legacy.close()

    let store = try LedgerStore.onDisk(at: url, actorId: EntityID())
    #expect(try store.writer.read { try Ledger.fetchCount($0) } == 0)
    #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("Receipts/old").path))
    let (ledger, _) = try store.createLedger(name: "新账本", currency: "JPY", myName: "innei")
    #expect(try store.writer.read { try Ledger.fetchOne($0, key: ledger.id) }?.name == "新账本")

    let reopened = try LedgerStore.onDisk(at: url, actorId: store.actorId)
    #expect(try reopened.writer.read { try Ledger.fetchCount($0) } == 1)
}

private func legacyFile(_ identifiers: [String]) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("ledger.sqlite")
    let queue = try DatabaseQueue(path: url.path)
    try queue.write { db in
        try db.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY)")
        for identifier in identifiers { try db.execute(sql: "INSERT INTO grdb_migrations VALUES (?)", arguments: [identifier]) }
        try db.execute(sql: "CREATE TABLE ledger (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL)")
    }
    try queue.close()
    return url
}

@Test func aDatabaseFromTheOldestBuildWithOnlyV1IsStillWiped() throws {
    let url = try legacyFile(["v1"])
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = try LedgerStore.onDisk(at: url, actorId: EntityID())
    #expect(try store.writer.read { try $0.tableExists("message") })
}

@Test func aDatabaseFromANewerBuildIsNotWipedOnDowngrade() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("ledger.sqlite")
    let actor = EntityID()
    do {
        let store = try LedgerStore.onDisk(at: url, actorId: actor)
        try store.createLedger(name: "未来", currency: "JPY", myName: "innei")
        try store.writer.write { try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('entity-id-v2')") }
    }
    let reopened = try LedgerStore.onDisk(at: url, actorId: actor)
    #expect(try reopened.writer.read { try Ledger.fetchCount($0) } == 1)
}

@Test func newIdsSortAfterEveryStoredRowEvenIfTheClockWentBack() throws {
    let queue = try DatabaseQueue()
    let store = try LedgerStore(writer: queue, actorId: EntityID())
    let ahead = EntityID(rawValue: EntityID().rawValue + (600_000 << 22))
    try queue.write { try $0.execute(sql: "INSERT INTO conversation (id, scope, createdAt, updatedAt) VALUES (?, 'home', ?, ?)", arguments: [ahead, Date(), Date()]) }
    _ = try LedgerStore(writer: queue, actorId: store.actorId)
    #expect(EntityID() > ahead)
}
