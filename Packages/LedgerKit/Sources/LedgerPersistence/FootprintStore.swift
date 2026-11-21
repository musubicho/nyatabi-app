import Foundation
import GRDB
import LedgerDomain
import Synchronization

// Track points are high-frequency and device-only, so they live in their own file: never in the ledger database, the action log or the iCloud backup.
public final class FootprintStore: Sendable {
    public let writer: any DatabaseWriter
    private let workouts = Mutex<WorkoutRouteStore?>(nil)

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
        migrator.registerMigration("footprint-visits") { db in
            try db.alter(table: "trackPoint") { $0.add(column: "segmentID", .text) }
            try db.execute(sql: """
                CREATE INDEX trackPoint_on_fix ON trackPoint(t, latitude, longitude);
                CREATE TABLE footprintVisit (
                    id TEXT PRIMARY KEY NOT NULL, startedAt DOUBLE NOT NULL, endedAt DOUBLE NOT NULL,
                    latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, hasStay BOOLEAN NOT NULL,
                    geocodeKey TEXT, countryCode TEXT, city TEXT, timeZone TEXT, decision TEXT NOT NULL, manual BOOLEAN NOT NULL);
                CREATE INDEX footprintVisit_on_geocode ON footprintVisit(geocodeKey);
                CREATE TABLE footprintCityName (key TEXT PRIMARY KEY NOT NULL, countryCode TEXT NOT NULL, city TEXT NOT NULL, timeZone TEXT);
                CREATE TABLE footprintRecognitionState (id INTEGER PRIMARY KEY CHECK(id = 1), token TEXT NOT NULL, indexedPoints INTEGER NOT NULL);
                INSERT INTO footprintRecognitionState VALUES (1, '\(UUID().uuidString)', -1);
                INSERT OR IGNORE INTO footprintVisit (id, startedAt, endedAt, latitude, longitude, hasStay, countryCode, city, decision, manual)
                SELECT printf('check-in|%s|%s|%.6f', countryCode, city, firstAt), firstAt, firstAt, latitude, longitude, 1, countryCode, city, 'visited', 1 FROM city;
                INSERT OR IGNORE INTO footprintVisit (id, startedAt, endedAt, latitude, longitude, hasStay, countryCode, city, decision, manual)
                SELECT printf('check-in|%s|%s|%.6f', countryCode, city, lastAt), lastAt, lastAt, latitude, longitude, 1, countryCode, city, 'visited', 1 FROM city;
                DROP TABLE city;
                """)
        }
        migrator.registerMigration("footprint-review-is-transit") { db in
            try db.execute(sql: "UPDATE footprintVisit SET decision = 'transit' WHERE decision = 'review'")
        }
        migrator.registerMigration("footprint-classification-v1", migrate: Self.migrateAnalysis)
        migrator.registerMigration("footprint-home-periods", migrate: Self.migrateHomes)
        migrator.registerMigration("footprint-outings", migrate: Self.migrateOutings)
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
                try db.execute(sql: "INSERT INTO trackPoint (t, latitude, longitude, accuracy, source, segmentID) VALUES (?, ?, ?, ?, ?, ?)",
                               arguments: [point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy, point.source.rawValue, point.segmentID])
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

    public func attach(_ store: WorkoutRouteStore?) {
        workouts.withLock { $0 = store }
    }

    public func points(in intervals: [DateInterval]) throws -> [TrackPoint] {
        let own = try ownPoints(in: intervals)
        guard let routes = try workoutRoutes(in: intervals), !routes.isEmpty else { return own }
        return TrackMerge.merge(own, routes: routes)
    }

    private func workoutRoutes(in intervals: [DateInterval]) throws -> [WorkoutRoute]? {
        guard let store = workouts.withLock({ $0 }) else { return nil }
        return try store.routes(in: intervals)
    }

    private func ownPoints(in intervals: [DateInterval]) throws -> [TrackPoint] {
        guard !intervals.isEmpty else { return [] }
        let clause = intervals.map { _ in "(t >= ? AND t < ?)" }.joined(separator: " OR ")
        let arguments = StatementArguments(intervals.flatMap { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] })
        return try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM trackPoint WHERE \(clause) ORDER BY t", arguments: arguments).map { row in
                TrackPoint(at: Date(timeIntervalSince1970: row["t"]), latitude: row["latitude"], longitude: row["longitude"],
                          accuracy: row["accuracy"], source: TrackSource(rawValue: row["source"]) ?? .coarse, segmentID: row["segmentID"])
            }
        }
    }

    public func hasPoints(in intervals: [DateInterval]) throws -> Bool {
        guard !intervals.isEmpty else { return false }
        if let routes = try workoutRoutes(in: intervals), !routes.isEmpty { return try !points(in: intervals).isEmpty }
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
            try db.execute(sql: "DELETE FROM footprintAssessment; DELETE FROM footprintCorrection; DELETE FROM footprintImportMember; DELETE FROM footprintImportContext;")
            try db.execute(sql: "DELETE FROM trackPoint; DELETE FROM manualSession; DELETE FROM place; DELETE FROM homePeriod; DELETE FROM stay; DELETE FROM footprintVisit; DELETE FROM footprintCityName; DELETE FROM watchRecording; DELETE FROM watchCheckIn;")
            try db.execute(sql: "UPDATE footprintRecognitionState SET token = ?, indexedPoints = -1 WHERE id = 1", arguments: [UUID().uuidString])
            try db.execute(sql: "INSERT OR REPLACE INTO watchImportState (id, clearedAt) VALUES (1, ?)", arguments: [date.timeIntervalSince1970])
        }
        try workouts.withLock({ $0 })?.clearRoutes()
    }

    static func sessions(_ db: Database, _ filter: String, _ arguments: StatementArguments) throws -> [ManualSession] {
        try Row.fetchAll(db, sql: "SELECT * FROM manualSession \(filter) ORDER BY startsAt", arguments: arguments).map { row in
            ManualSession(id: EntityID(rawValue: row["id"]), ledgerId: (row["ledgerId"] as Int64?).map(EntityID.init(rawValue:)),
                          startsAt: Date(timeIntervalSince1970: row["startsAt"]), endsAt: (row["endsAt"] as Double?).map(Date.init(timeIntervalSince1970:)))
        }
    }
}
