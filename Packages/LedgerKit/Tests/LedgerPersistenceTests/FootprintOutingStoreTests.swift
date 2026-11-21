import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private let shippedMigrations = ["footprint-v1", "watch-batches", "everyday-v1", "watch-journeys", "footprint-visits",
                                 "footprint-review-is-transit", "footprint-classification-v1", "footprint-home-periods"]

@Test func anOutingIsASessionWithoutALedger() throws {
    let store = try FootprintStore.inMemory()
    let outing = try store.startOuting(at: Date(timeIntervalSince1970: 100))
    #expect(outing.ledgerId == nil)
    #expect(try store.startOuting(at: Date(timeIntervalSince1970: 200)).id == outing.id)
    try store.endOuting(id: outing.id, at: Date(timeIntervalSince1970: 300))
    #expect(try store.sessions() == [ManualSession(id: outing.id, ledgerId: nil, startsAt: Date(timeIntervalSince1970: 100), endsAt: Date(timeIntervalSince1970: 300))])
}

@Test func endingAnOutingLeavesTripSessionsOpen() throws {
    let store = try FootprintStore.inMemory()
    let trip = EntityID()
    try store.startSession(ledgerId: trip, at: Date(timeIntervalSince1970: 100))
    let outing = try store.startOuting(at: Date(timeIntervalSince1970: 150))
    try store.endOuting(id: outing.id, at: Date(timeIntervalSince1970: 200))
    let sessions = try store.sessions()
    #expect(sessions.first { $0.ledgerId == trip }?.endsAt == nil)
    #expect(sessions.first { $0.isOuting }?.endsAt == Date(timeIntervalSince1970: 200))
}

@Test func tripSessionsFromBeforeOutingsSurviveTheMigration() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("footprint.sqlite")
    let trip = EntityID()
    let old = try DatabaseQueue(path: url.path)
    try old.write { db in
        try db.execute(sql: "CREATE TABLE manualSession (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL, startsAt DOUBLE NOT NULL, endsAt DOUBLE)")
        try db.execute(sql: "INSERT INTO manualSession (id, ledgerId, startsAt, endsAt) VALUES (1, ?, 100, 200)", arguments: [trip.rawValue])
        try db.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY)")
        for identifier in shippedMigrations { try db.execute(sql: "INSERT INTO grdb_migrations VALUES (?)", arguments: [identifier]) }
    }
    try old.close()
    let store = try FootprintStore.onDisk(at: url)
    #expect(try store.sessions() == [ManualSession(id: EntityID(rawValue: 1), ledgerId: trip, startsAt: Date(timeIntervalSince1970: 100), endsAt: Date(timeIntervalSince1970: 200))])
    #expect(try store.startOuting(at: Date(timeIntervalSince1970: 300)).ledgerId == nil)
}
