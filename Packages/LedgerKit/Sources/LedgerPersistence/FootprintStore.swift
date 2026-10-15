import Foundation
import GRDB
import LedgerDomain

// Track points are high-frequency and device-only, so they live in their own file: never in the ledger database, the action log or the iCloud backup.
public final class FootprintStore: Sendable {
    public let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) throws {
        self.writer = writer
        var migrator = DatabaseMigrator()
        migrator.registerMigration("footprint-v1") { db in
            try db.execute(sql: """
                CREATE TABLE trackPoint (t DOUBLE NOT NULL, latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, accuracy DOUBLE NOT NULL, source TEXT NOT NULL);
                CREATE INDEX trackPoint_on_t ON trackPoint(t);
                CREATE TABLE manualSession (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL, startsAt DOUBLE NOT NULL, endsAt DOUBLE);
                """)
        }
        migrator.registerMigration("watch-batches") { db in
            try db.execute(sql: """
                CREATE TABLE watchBatch (id TEXT PRIMARY KEY NOT NULL);
                CREATE UNIQUE INDEX watchPoint_on_t ON trackPoint(t) WHERE source = 'watch';
                """)
        }
        migrator.registerMigration("everyday-v1") { db in
            try db.execute(sql: """
                CREATE TABLE place (id INTEGER PRIMARY KEY NOT NULL, kind TEXT NOT NULL, name TEXT, latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL,
                                    radius DOUBLE NOT NULL, origin TEXT NOT NULL, state TEXT NOT NULL, createdAt DOUBLE NOT NULL);
                CREATE TABLE stay (arrivedAt DOUBLE NOT NULL, departedAt DOUBLE NOT NULL, latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, accuracy DOUBLE NOT NULL);
                CREATE UNIQUE INDEX stay_on_visit ON stay(arrivedAt, departedAt);
                CREATE INDEX stay_on_departedAt ON stay(departedAt);
                CREATE TABLE city (countryCode TEXT NOT NULL, city TEXT NOT NULL, firstAt DOUBLE NOT NULL, lastAt DOUBLE NOT NULL,
                                   latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, PRIMARY KEY (countryCode, city));
                """)
        }
        migrator.registerMigration("watch-journeys") { db in
            try db.execute(sql: """
                CREATE TABLE watchRecording (id TEXT PRIMARY KEY NOT NULL, ledgerId INTEGER, startsAt DOUBLE NOT NULL, lastAt DOUBLE NOT NULL);
                CREATE TABLE watchCheckIn (id TEXT PRIMARY KEY NOT NULL, ledgerId INTEGER, name TEXT, t DOUBLE NOT NULL,
                                          latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, accuracy DOUBLE NOT NULL);
                CREATE INDEX watchCheckIn_on_ledger ON watchCheckIn(ledgerId, t);
                CREATE TABLE watchImportState (id INTEGER PRIMARY KEY CHECK(id = 1), clearedAt DOUBLE NOT NULL);
                """)
        }
        try migrator.migrate(writer)
    }

    public static func onDisk(at url: URL) throws -> FootprintStore {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try FootprintStore(writer: try DatabasePool(path: url.path))
    }

    public static func inMemory() throws -> FootprintStore {
        try FootprintStore(writer: try DatabaseQueue())
    }

    public func append(_ points: [TrackPoint]) throws {
        try writer.write { db in
            for point in points {
                try db.execute(sql: "INSERT INTO trackPoint (t, latitude, longitude, accuracy, source) VALUES (?, ?, ?, ?, ?)",
                               arguments: [point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy, point.source.rawValue])
            }
        }
    }

    @discardableResult
    public func appendWatch(_ points: [TrackPoint], batchID: String) throws -> Bool {
        try writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO watchBatch (id) VALUES (?)", arguments: [batchID])
            guard db.changesCount > 0 else { return false }
            for point in points {
                try db.execute(sql: "INSERT OR IGNORE INTO trackPoint (t, latitude, longitude, accuracy, source) VALUES (?, ?, ?, ?, ?)",
                               arguments: [point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy, TrackSource.watch.rawValue])
            }
            return true
        }
    }

    public func points(in intervals: [DateInterval]) throws -> [TrackPoint] {
        guard !intervals.isEmpty else { return [] }
        let clause = intervals.map { _ in "(t >= ? AND t < ?)" }.joined(separator: " OR ")
        let arguments = StatementArguments(intervals.flatMap { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] })
        return try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM trackPoint WHERE \(clause) ORDER BY t", arguments: arguments).map { row in
                TrackPoint(at: Date(timeIntervalSince1970: row["t"]), latitude: row["latitude"], longitude: row["longitude"],
                           accuracy: row["accuracy"], source: TrackSource(rawValue: row["source"]) ?? .coarse)
            }
        }
    }

    public func hasPoints(in intervals: [DateInterval]) throws -> Bool {
        guard !intervals.isEmpty else { return false }
        let clause = intervals.map { _ in "(t >= ? AND t < ?)" }.joined(separator: " OR ")
        let arguments = StatementArguments(intervals.flatMap { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] })
        return try writer.read { try Bool.fetchOne($0, sql: "SELECT EXISTS (SELECT 1 FROM trackPoint WHERE \(clause))", arguments: arguments) ?? false }
    }

    @discardableResult
    public func startSession(ledgerId: EntityID, at date: Date) throws -> ManualSession {
        try writer.write { db in
            if let open = try Self.sessions(db, "WHERE ledgerId = ? AND endsAt IS NULL", [ledgerId.rawValue]).first { return open }
            let session = ManualSession(id: EntityID(), ledgerId: ledgerId, startsAt: date, endsAt: nil)
            try db.execute(sql: "INSERT INTO manualSession (id, ledgerId, startsAt) VALUES (?, ?, ?)",
                           arguments: [session.id.rawValue, ledgerId.rawValue, date.timeIntervalSince1970])
            return session
        }
    }

    public func endSession(ledgerId: EntityID, at date: Date) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE manualSession SET endsAt = ? WHERE ledgerId = ? AND endsAt IS NULL", arguments: [date.timeIntervalSince1970, ledgerId.rawValue])
        }
    }

    public func sessions() throws -> [ManualSession] {
        try writer.read { try Self.sessions($0, "", []) }
    }

    public func deleteSessions(ledgerId: EntityID) throws {
        try writer.write { try $0.execute(sql: "DELETE FROM manualSession WHERE ledgerId = ?", arguments: [ledgerId.rawValue]) }
    }

    public func clearAll(at date: Date = Date()) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM trackPoint; DELETE FROM manualSession; DELETE FROM place; DELETE FROM stay; DELETE FROM city; DELETE FROM watchRecording; DELETE FROM watchCheckIn;")
            try db.execute(sql: "INSERT OR REPLACE INTO watchImportState (id, clearedAt) VALUES (1, ?)", arguments: [date.timeIntervalSince1970])
        }
    }

    private static func sessions(_ db: Database, _ filter: String, _ arguments: StatementArguments) throws -> [ManualSession] {
        try Row.fetchAll(db, sql: "SELECT * FROM manualSession \(filter) ORDER BY startsAt", arguments: arguments).map { row in
            ManualSession(id: EntityID(rawValue: row["id"]), ledgerId: EntityID(rawValue: row["ledgerId"]),
                          startsAt: Date(timeIntervalSince1970: row["startsAt"]), endsAt: (row["endsAt"] as Double?).map(Date.init(timeIntervalSince1970:)))
        }
    }
}
