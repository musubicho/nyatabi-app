import Foundation
import GRDB
import LedgerDomain

// Routes read from HealthKit live in their own file outside every backup: App Review forbids keeping HealthKit data in iCloud.
public final class WorkoutRouteStore: Sendable {
    let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) throws {
        self.writer = writer
        var migrator = DatabaseMigrator()
        migrator.registerMigration("workouts-v1") { db in
            try db.execute(sql: """
                CREATE TABLE workout (id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, startsAt DOUBLE NOT NULL, endsAt DOUBLE NOT NULL);
                CREATE INDEX workout_on_time ON workout(startsAt, endsAt);
                CREATE TABLE workoutPoint (workoutId TEXT NOT NULL, t DOUBLE NOT NULL, latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, accuracy DOUBLE NOT NULL);
                CREATE INDEX workoutPoint_on_workout ON workoutPoint(workoutId, t);
                CREATE TABLE workoutSync (id INTEGER PRIMARY KEY CHECK(id = 1), anchor BLOB);
                """)
        }
        try migrator.migrate(writer)
    }

    public static func onDisk(at url: URL) throws -> WorkoutRouteStore {
        var folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return try WorkoutRouteStore(writer: try DatabasePool(path: url.path))
    }

    public static func inMemory() throws -> WorkoutRouteStore {
        try WorkoutRouteStore(writer: try DatabaseQueue())
    }

    public func save(_ route: WorkoutRoute) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM workoutPoint WHERE workoutId = ?", arguments: [route.id])
            try db.execute(sql: "INSERT OR REPLACE INTO workout (id, kind, startsAt, endsAt) VALUES (?, ?, ?, ?)",
                           arguments: [route.id, route.kind.rawValue, route.start.timeIntervalSince1970, route.end.timeIntervalSince1970])
            for point in route.points {
                try db.execute(sql: "INSERT INTO workoutPoint (workoutId, t, latitude, longitude, accuracy) VALUES (?, ?, ?, ?, ?)",
                               arguments: [route.id, point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy])
            }
        }
    }

    public func delete(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try writer.write { db in
            for id in ids {
                try db.execute(sql: "DELETE FROM workoutPoint WHERE workoutId = ?", arguments: [id])
                try db.execute(sql: "DELETE FROM workout WHERE id = ?", arguments: [id])
            }
        }
    }

    public func routes(in intervals: [DateInterval]) throws -> [WorkoutRoute] {
        guard !intervals.isEmpty else { return [] }
        return try writer.read { db in
            let overlap = intervals.map { _ in "(startsAt < ? AND endsAt >= ?)" }.joined(separator: " OR ")
            let bounds = StatementArguments(intervals.flatMap { [$0.end.timeIntervalSince1970, $0.start.timeIntervalSince1970] })
            let within = intervals.map { _ in "(t >= ? AND t < ?)" }.joined(separator: " OR ")
            let ranges = intervals.flatMap { [$0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970] }
            return try Row.fetchAll(db, sql: "SELECT * FROM workout WHERE \(overlap) ORDER BY startsAt", arguments: bounds).map { row in
                let id: String = row["id"]
                let points = try Row.fetchAll(db, sql: "SELECT * FROM workoutPoint WHERE workoutId = ? AND (\(within)) ORDER BY t",
                                              arguments: StatementArguments([id] as [any DatabaseValueConvertible] + ranges)).map { point in
                    TrackPoint(at: Date(timeIntervalSince1970: point["t"]), latitude: point["latitude"], longitude: point["longitude"],
                               accuracy: point["accuracy"], source: .workout)
                }
                return WorkoutRoute(id: id, kind: WorkoutKind(rawValue: row["kind"]) ?? .walk, start: Date(timeIntervalSince1970: row["startsAt"]),
                                    end: Date(timeIntervalSince1970: row["endsAt"]), points: points)
            }
        }
    }

    public func anchor() throws -> Data? {
        try writer.read { try Data.fetchOne($0, sql: "SELECT anchor FROM workoutSync WHERE id = 1") }
    }

    public func setAnchor(_ anchor: Data?) throws {
        try writer.write { try $0.execute(sql: "INSERT OR REPLACE INTO workoutSync (id, anchor) VALUES (1, ?)", arguments: [anchor]) }
    }

    public func clearRoutes() throws {
        try writer.write { try $0.execute(sql: "DELETE FROM workoutPoint; DELETE FROM workout;") }
    }

    public func ids(since date: Date) throws -> Set<String> {
        try writer.read { db in
            Set(try String.fetchAll(db, sql: "SELECT id FROM workout WHERE endsAt >= ?", arguments: [date.timeIntervalSince1970]))
        }
    }

    public func clearAll() throws {
        try writer.write { try $0.execute(sql: "DELETE FROM workoutPoint; DELETE FROM workout; DELETE FROM workoutSync;") }
    }
}
