import Foundation
import GRDB
import LedgerDomain

private struct MigratedHome {
    var id: Int64
    var center: GeoPoint
    var radius: Double
    var periods: [DateInterval]
}

extension FootprintStore {
    public func sparsePoints() throws -> [TrackPoint] {
        try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT min(t) AS t, latitude, longitude, accuracy, source, segmentID FROM trackPoint GROUP BY CAST(t / 1800 AS INTEGER) ORDER BY t
                """).map { row in
                TrackPoint(at: Date(timeIntervalSince1970: row["t"]), latitude: row["latitude"], longitude: row["longitude"], accuracy: row["accuracy"],
                           source: TrackSource(rawValue: row["source"]) ?? .coarse, segmentID: row["segmentID"])
            }
        }
    }

    static func migrateHomes(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE homePeriod (placeId INTEGER NOT NULL, startAt DOUBLE NOT NULL, endAt DOUBLE);
            CREATE INDEX homePeriod_on_place ON homePeriod(placeId);
            """)
        var homes: [MigratedHome] = try Row.fetchAll(db, sql: "SELECT id, latitude, longitude, radius, createdAt FROM place WHERE kind = 'home' AND state = 'confirmed'").map { row in
            let createdAt = Date(timeIntervalSince1970: row["createdAt"])
            return MigratedHome(id: row["id"], center: GeoPoint(latitude: row["latitude"], longitude: row["longitude"]), radius: row["radius"],
                                periods: [DateInterval(start: createdAt, end: .distantFuture)])
        }
        let decoded: [FootprintCorrection] = try Row.fetchAll(db, sql: "SELECT value FROM footprintCorrection").compactMap { row in
            try? JSONDecoder().decode(FootprintCorrection.self, from: row["value"] as Data)
        }
        let residences = decoded.filter { $0.role == .residence && $0.center != nil }.sorted { $0.range.start < $1.range.start }
        for correction in residences {
            guard let center = correction.center else { continue }
            if let index = homes.firstIndex(where: { $0.center.meters(to: center) <= max($0.radius, correction.radius) }) {
                homes[index].periods.append(correction.range)
            } else {
                let id = EntityID().rawValue
                try db.execute(sql: """
                    INSERT INTO place (id, kind, name, latitude, longitude, radius, origin, state, createdAt) VALUES (?, 'home', NULL, ?, ?, ?, 'pinned', 'confirmed', ?)
                    """, arguments: [id, center.latitude, center.longitude, correction.radius, correction.range.start.timeIntervalSince1970])
                homes.append(MigratedHome(id: id, center: center, radius: correction.radius, periods: [correction.range]))
            }
            try db.execute(sql: "DELETE FROM footprintCorrection WHERE id = ?", arguments: [correction.id.uuidString])
            if let scene = correction.scene, scene != FootprintScene.everyday {
                let kept = FootprintCorrection(range: correction.range, center: center, radius: correction.radius, scene: scene)
                try db.execute(sql: "INSERT INTO footprintCorrection VALUES (?, ?)", arguments: [kept.id.uuidString, try JSONEncoder().encode(kept)])
            }
        }
        for home in homes {
            for period in home.periods.sorted(by: { $0.start < $1.start }) {
                try db.execute(sql: "INSERT INTO homePeriod VALUES (?, ?, ?)", arguments: [home.id, period.start.timeIntervalSince1970, end(period)])
                // Stored results predate homes; removing them lets background sorting classify these days again with the home in place.
                try db.execute(sql: "DELETE FROM footprintAssessment WHERE t >= ? AND t < ?",
                               arguments: [period.start.timeIntervalSince1970, end(period) ?? Double.greatestFiniteMagnitude])
            }
        }
    }

    static func end(_ period: DateInterval) -> Double? {
        period.end >= .distantFuture ? nil : period.end.timeIntervalSince1970
    }

    static func periods(_ db: Database) throws -> [Int64: [DateInterval]] {
        try Row.fetchAll(db, sql: "SELECT placeId, startAt, endAt FROM homePeriod ORDER BY startAt").reduce(into: [:]) { result, row in
            let end = (row["endAt"] as Double?).map(Date.init(timeIntervalSince1970:)) ?? .distantFuture
            result[row["placeId"], default: []].append(DateInterval(start: Date(timeIntervalSince1970: row["startAt"]), end: end))
        }
    }

    static func savePeriods(_ db: Database, of place: FrequentPlace) throws {
        try db.execute(sql: "DELETE FROM homePeriod WHERE placeId = ?", arguments: [place.id.rawValue])
        for period in place.periods {
            try db.execute(sql: "INSERT INTO homePeriod VALUES (?, ?, ?)", arguments: [place.id.rawValue, period.start.timeIntervalSince1970, end(period)])
        }
    }

    static func homes(_ db: Database) throws -> [FootprintHome] {
        try Row.fetchAll(db, sql: """
            SELECT latitude, longitude, radius, startAt, endAt FROM homePeriod JOIN place ON place.id = placeId
            WHERE kind = 'home' AND state = 'confirmed' ORDER BY startAt, placeId
            """).map { row in
            let end = (row["endAt"] as Double?).map(Date.init(timeIntervalSince1970:)) ?? .distantFuture
            return FootprintHome(center: GeoPoint(latitude: row["latitude"], longitude: row["longitude"]), radius: row["radius"],
                                 period: DateInterval(start: Date(timeIntervalSince1970: row["startAt"]), end: end))
        }
    }
}
