import Foundation
import GRDB
import LedgerDomain

extension FootprintStore {
    static func migrateAnalysis(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE footprintAnalysisState (id INTEGER PRIMARY KEY CHECK(id = 1), revision INTEGER NOT NULL);
            INSERT INTO footprintAnalysisState VALUES (1, 0);
            CREATE TABLE footprintAssessment (key TEXT PRIMARY KEY, t DOUBLE NOT NULL, value BLOB NOT NULL, version INTEGER NOT NULL, inputRevision INTEGER NOT NULL, endsAt DOUBLE NOT NULL);
            CREATE INDEX footprintAssessment_on_t ON footprintAssessment(t);
            CREATE TABLE footprintCorrection (id TEXT PRIMARY KEY, value BLOB NOT NULL);
            CREATE TABLE footprintImportContext (id TEXT PRIMARY KEY, kind TEXT NOT NULL, origin TEXT NOT NULL);
            CREATE TABLE footprintImportMember (batch TEXT NOT NULL, key TEXT NOT NULL, isNew BOOLEAN NOT NULL, PRIMARY KEY(batch, key));
            """)
        for table in ["trackPoint", "stay", "place", "manualSession", "footprintCorrection", "footprintImportContext"] {
            for event in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: """
                    CREATE TRIGGER analysis_\(table)_\(event) AFTER \(event) ON \(table) BEGIN
                    UPDATE footprintAnalysisState SET revision = revision + 1 WHERE id = 1;
                    END;
                    """)
            }
        }
    }

    public struct AnalysisSnapshot: Sendable {
        public var revision: Int64
        public var fingerprint: String
        public var input: FootprintAnalysisInput
        public var previous: [FootprintAssessment]
        public var batchKeys: Set<String>
        public var newKeys: Set<String>
        public var context: FootprintContext
        public var importTripKeys: Set<String>

        public func input(in range: DateInterval, batch: UUID?, context: FootprintContext) -> FootprintAnalysisInput {
            var value = input
            for point in value.points {
                let fix = FootprintFix(point)
                guard range.start <= fix.at, fix.at < range.end, batch == nil || batchKeys.contains(fix.key) else { continue }
                value.contexts[fix] = context == .trip || importTripKeys.contains(fix.key) ? .trip : nil
            }
            return value
        }
    }

    public enum AnalysisError: Error, LocalizedError {
        case outdated, conflicting, invalidCorrection

        public var errorDescription: String? {
            switch self {
            case .outdated: String(localized: "Footprints changed during analysis. Please analyze again.", bundle: .module)
            case .conflicting: String(localized: "Some corrections conflict. Adjust their dates or remove a correction before applying.", bundle: .module)
            case .invalidCorrection: String(localized: "A correction needs valid dates, a type and a valid location when provided.", bundle: .module)
            }
        }
    }

    public func setImportContext(_ batch: UUID, _ context: FootprintContext) throws {
        try writer.write { try $0.execute(sql: "UPDATE footprintImportContext SET kind = ? WHERE id = ?", arguments: [context.rawValue, batch.uuidString]) }
    }

    public func registerImport(_ points: [TrackPoint], newKeys: Set<String>, id: UUID, progress: (Double) -> Void = { _ in }) throws {
        try writer.write { db in
            try db.execute(sql: "INSERT INTO footprintImportContext VALUES (?, 'uncertain', 'import')", arguments: [id.uuidString])
            for (index, point) in points.enumerated() {
                let key = FootprintFix(point).key
                try db.execute(sql: "INSERT OR IGNORE INTO footprintImportMember VALUES (?, ?, ?)", arguments: [id.uuidString, key, newKeys.contains(key)])
                if index.isMultiple(of: 1_000) { progress(Double(index) / Double(points.count)) }
            }
            progress(1)
        }
    }

    public func unclassifiedRange() throws -> DateInterval? {
        try writer.read { db in
            let row = try Row.fetchOne(db, sql: """
                SELECT min(t) AS first, max(t) AS last FROM trackPoint p WHERE NOT EXISTS (SELECT 1 FROM footprintAssessment a WHERE a.t = p.t)
                """)
            guard let first = row?["first"] as Double?, let last = row?["last"] as Double? else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: first), end: Date(timeIntervalSince1970: last))
        }
    }

    public func outdatedAssessmentCount() throws -> Int {
        try writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM footprintAssessment WHERE version < ?", arguments: [FootprintClassifier.version]) ?? 0 }
    }

    public func analysisSnapshot(trips: [DateInterval], batch: UUID? = nil, range: DateInterval? = nil) throws -> AnalysisSnapshot {
        try writer.read { db in
            let bounds = range ?? DateInterval(start: .distantPast, end: .distantFuture)
            let window: StatementArguments = [bounds.start.timeIntervalSince1970, bounds.end.timeIntervalSince1970]
            let points = try Row.fetchAll(db, sql: "SELECT * FROM trackPoint WHERE t >= ? AND t < ? ORDER BY t, latitude, longitude", arguments: window).map { row in
                TrackPoint(at: Date(timeIntervalSince1970: row["t"]), latitude: row["latitude"], longitude: row["longitude"], accuracy: row["accuracy"],
                           source: TrackSource(rawValue: row["source"]) ?? .coarse, segmentID: row["segmentID"])
            }
            let declared = try Set(String.fetchAll(db, sql: """
                SELECT key FROM footprintImportMember JOIN footprintImportContext ON batch = id WHERE kind = 'trip' AND id != ?
                """, arguments: [batch?.uuidString ?? ""]))
            let contexts = Dictionary(points.filter { declared.contains(FootprintFix($0).key) }.map { (FootprintFix($0), FootprintContext.trip) }, uniquingKeysWith: { first, _ in first })
            let zones = try Row.fetchAll(db, sql: "SELECT key, timeZone FROM footprintCityName WHERE timeZone IS NOT NULL")
                .reduce(into: [String: String]()) { $0[$1["key"]] = $1["timeZone"] }
            let stays = try Row.fetchAll(db, sql: "SELECT * FROM stay WHERE departedAt >= ? AND arrivedAt < ? ORDER BY arrivedAt", arguments: window).map { row in
                Stay(arrivedAt: Date(timeIntervalSince1970: row["arrivedAt"]), departedAt: Date(timeIntervalSince1970: row["departedAt"]),
                     center: GeoPoint(latitude: row["latitude"], longitude: row["longitude"]), accuracy: row["accuracy"])
            }
            let members = try Row.fetchAll(db, sql: "SELECT key, isNew FROM footprintImportMember WHERE batch = ?", arguments: [batch?.uuidString ?? ""])
            return AnalysisSnapshot(revision: try Self.analysisRevision(db), fingerprint: try Self.analysisFingerprint(db, through: points.last?.at),
                                    input: FootprintAnalysisInput(points: points, trips: trips, contexts: contexts, timeZones: zones,
                                                                  corrections: try Self.corrections(db), stays: stays, homes: try Self.homes(db)),
                                    previous: try Self.assessments(db, range: bounds), batchKeys: Set(members.map { $0["key"] }),
                                    newKeys: Set(members.filter { $0["isNew"] as Bool }.map { $0["key"] }),
                                    context: try String.fetchOne(db, sql: "SELECT kind FROM footprintImportContext WHERE id = ?", arguments: [batch?.uuidString ?? ""])
                                        .flatMap(FootprintContext.init(rawValue:)) ?? .uncertain,
                                    importTripKeys: try Set(String.fetchAll(db, sql: """
                                        SELECT key FROM footprintImportMember JOIN footprintImportContext ON batch = id
                                        WHERE kind = 'trip' AND origin = 'import' AND id != ?
                                        """, arguments: [batch?.uuidString ?? ""])))
        }
    }

    public func assessments(in range: DateInterval) throws -> [FootprintAssessment] {
        try writer.read { db in
            let corrections = try Self.corrections(db)
            return try Self.assessments(db, range: range).flatMap { FootprintCorrection.fragments(corrections, of: $0) }
                .filter { $0.fix.at < range.end && ($0.fix.at >= range.start || $0.fix.at.addingTimeInterval($0.staySeconds) > range.start) }
        }
    }

    public func saveCorrection(_ correction: FootprintCorrection) throws {
        guard correction.range.duration > 0, correction.range.duration.isFinite || correction.range.end == .distantFuture,
              correction.radius.isFinite, correction.radius > 0, correction.scene != nil || correction.role != nil,
              correction.center.map({ (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude) }) ?? (correction.role != .residence)
        else { throw AnalysisError.invalidCorrection }
        try writer.write { db in
            let others = try Self.corrections(db).filter { $0.id != correction.id }
            guard !FootprintCorrection.hasConflicts(others + [correction]) else { throw AnalysisError.conflicting }
            try db.execute(sql: "INSERT OR REPLACE INTO footprintCorrection VALUES (?, ?)", arguments: [correction.id.uuidString, try JSONEncoder().encode(correction)])
        }
    }

    public func corrections() throws -> [FootprintCorrection] { try writer.read(Self.corrections) }

    public func deleteCorrection(id: UUID) throws {
        try writer.write { try $0.execute(sql: "DELETE FROM footprintCorrection WHERE id = ?", arguments: [id.uuidString]) }
    }

    public func applyAnalysis(_ results: [FootprintAssessment], snapshot: AnalysisSnapshot,
                              batch: UUID? = nil, context: FootprintContext = .uncertain, historyKeys: Set<String>? = nil) throws {
        try writer.write { db in
            guard try Self.analysisFingerprint(db, through: snapshot.input.points.last?.at) == snapshot.fingerprint else { throw AnalysisError.outdated }
            try Task.checkCancellation()
            let encoder = JSONEncoder(), revision = try Self.analysisRevision(db)
            for result in results {
                try Task.checkCancellation()
                try db.execute(sql: "INSERT OR REPLACE INTO footprintAssessment VALUES (?, ?, ?, ?, ?, ?)",
                               arguments: [result.fix.key, result.fix.at.timeIntervalSince1970, try encoder.encode(result), FootprintClassifier.version, revision,
                                           result.fix.at.addingTimeInterval(result.staySeconds).timeIntervalSince1970])
            }
            if let historyKeys {
                let id = UUID().uuidString
                try db.execute(sql: "INSERT INTO footprintImportContext VALUES (?, ?, 'history')", arguments: [id, context.rawValue])
                for key in historyKeys {
                    try db.execute(sql: "DELETE FROM footprintImportMember WHERE key = ? AND batch IN (SELECT id FROM footprintImportContext WHERE origin = 'history')", arguments: [key])
                    try db.execute(sql: "INSERT INTO footprintImportMember VALUES (?, ?, 0)", arguments: [id, key])
                }
                try db.execute(sql: "DELETE FROM footprintImportContext WHERE origin = 'history' AND NOT EXISTS (SELECT 1 FROM footprintImportMember WHERE batch = id)")
            } else if let batch {
                try db.execute(sql: "UPDATE footprintImportContext SET kind = ? WHERE id = ?", arguments: [context.rawValue, batch.uuidString])
            }
            try db.execute(sql: "UPDATE footprintAnalysisState SET revision = revision + 1 WHERE id = 1")
        }
    }

    // Points and stays recorded after the snapshot's last point leave it valid; they are classified on the next pass.
    static func analysisFingerprint(_ db: Database, through end: Date?) throws -> String {
        let limit = end?.timeIntervalSince1970 ?? -Double.greatestFiniteMagnitude
        let parts = try [
            "SELECT count(*), total(t), total(latitude), total(longitude), total(accuracy) FROM trackPoint WHERE t <= ?",
            "SELECT count(*), total(arrivedAt), total(departedAt), total(latitude), total(longitude) FROM stay WHERE departedAt <= ?",
        ].map { sql in try Row.fetchOne(db, sql: sql, arguments: [limit]).map { "\($0)" } ?? "" }
        let others = try [
            "SELECT group_concat(id || ':' || hex(value), ',') FROM (SELECT * FROM footprintCorrection ORDER BY id)",
            "SELECT group_concat(id || ':' || kind, ',') FROM (SELECT * FROM footprintImportContext ORDER BY id)",
            "SELECT count(*) || ':' || total(isNew) FROM footprintImportMember",
            """
            SELECT group_concat(placeId || ':' || startAt || ':' || ifnull(endAt, '-') || ':' || latitude || ':' || longitude || ':' || radius || ':' || state, ',')
            FROM (SELECT * FROM homePeriod JOIN place ON place.id = placeId WHERE kind = 'home' ORDER BY placeId, startAt)
            """,
        ].map { try String.fetchOne(db, sql: $0) ?? "" }
        return (parts + others).joined(separator: "|")
    }

    static func analysisRevision(_ db: Database) throws -> Int64 {
        guard let revision = try Int64.fetchOne(db, sql: "SELECT revision FROM footprintAnalysisState WHERE id = 1") else { throw AnalysisError.outdated }
        return revision
    }

    static func corrections(_ db: Database) throws -> [FootprintCorrection] {
        try Data.fetchAll(db, sql: "SELECT value FROM footprintCorrection ORDER BY id").map { try JSONDecoder().decode(FootprintCorrection.self, from: $0) }
    }

    static func assessments(_ db: Database, range: DateInterval = DateInterval(start: .distantPast, end: .distantFuture)) throws -> [FootprintAssessment] {
        try Data.fetchAll(db, sql: "SELECT value FROM footprintAssessment WHERE endsAt >= ? AND t < ? ORDER BY t, key",
                          arguments: [range.start.timeIntervalSince1970, range.end.timeIntervalSince1970])
            .map { try JSONDecoder().decode(FootprintAssessment.self, from: $0) }
    }
}
