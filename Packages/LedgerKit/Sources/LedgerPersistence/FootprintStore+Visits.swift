import Foundation
import GRDB
import LedgerDomain

extension FootprintStore {
    public struct RecognitionState: Sendable {
        public var token: String
        public var indexedPoints: Int
    }

    public struct CityName: Sendable {
        public var countryCode: String
        public var city: String
        public var timeZoneIdentifier: String?

        public init(countryCode: String, city: String, timeZoneIdentifier: String?) {
            self.countryCode = countryCode
            self.city = city
            self.timeZoneIdentifier = timeZoneIdentifier
        }
    }

    public func recognitionState() throws -> RecognitionState {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT token, indexedPoints FROM footprintRecognitionState WHERE id = 1") else {
                throw DatabaseError(message: "Missing footprint recognition state")
            }
            return RecognitionState(token: row["token"], indexedPoints: row["indexedPoints"])
        }
    }

    public func invalidateRecognition() throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE footprintRecognitionState SET token = ?, indexedPoints = -1 WHERE id = 1", arguments: [UUID().uuidString])
        }
    }

    public func visits() throws -> [FootprintVisit] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM footprintVisit ORDER BY startedAt, id").compactMap { row in
                guard let decision = FootprintVisit.Decision(rawValue: row["decision"]) else { return nil }
                return FootprintVisit(id: row["id"], startedAt: Date(timeIntervalSince1970: row["startedAt"]),
                                      endedAt: Date(timeIntervalSince1970: row["endedAt"]), center: GeoPoint(latitude: row["latitude"], longitude: row["longitude"]),
                                      hasStay: row["hasStay"], countryCode: row["countryCode"], city: row["city"],
                                      timeZoneIdentifier: row["timeZone"], decision: decision)
            }
        }
    }

    @discardableResult
    public func saveDetectedVisits(_ visits: [FootprintVisit], pointCount: Int, token: String) throws -> Bool {
        try writer.write { db in
            guard try String.fetchOne(db, sql: "SELECT token FROM footprintRecognitionState WHERE id = 1") == token else { return false }
            try db.execute(sql: "CREATE TEMP TABLE IF NOT EXISTS footprintDetectedID (id TEXT PRIMARY KEY); DELETE FROM footprintDetectedID;")
            for visit in visits {
                try db.execute(sql: "INSERT INTO footprintDetectedID VALUES (?)", arguments: [visit.id])
                try db.execute(sql: """
                    INSERT INTO footprintVisit (id, startedAt, endedAt, latitude, longitude, hasStay, geocodeKey, decision, manual)
                    VALUES (?, ?, ?, ?, ?, ?, ?, 'unresolved', 0)
                    ON CONFLICT(id) DO UPDATE SET startedAt = excluded.startedAt, endedAt = excluded.endedAt,
                    hasStay = max(hasStay, excluded.hasStay),
                    decision = CASE WHEN manual = 0 AND city IS NOT NULL AND excluded.hasStay = 1 THEN 'visited' ELSE decision END
                    """, arguments: [visit.id, visit.startedAt.timeIntervalSince1970, visit.endedAt.timeIntervalSince1970,
                                       visit.center.latitude, visit.center.longitude, visit.hasStay, visit.geocodeKey])
            }
            try db.execute(sql: """
                DELETE FROM footprintVisit WHERE manual = 0 AND id LIKE 'track|%'
                AND NOT EXISTS (SELECT 1 FROM footprintDetectedID WHERE footprintDetectedID.id = footprintVisit.id)
                """)
            try db.execute(sql: "UPDATE footprintRecognitionState SET indexedPoints = ? WHERE id = 1", arguments: [pointCount])
            return true
        }
    }

    public func cachedCityName(key: String) throws -> CityName? {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM footprintCityName WHERE key = ?", arguments: [key]) else { return nil }
            return CityName(countryCode: row["countryCode"], city: row["city"], timeZoneIdentifier: row["timeZone"])
        }
    }

    @discardableResult
    public func resolveVisits(key: String, name: CityName, token: String) throws -> Bool {
        try writer.write { db in
            guard try String.fetchOne(db, sql: "SELECT token FROM footprintRecognitionState WHERE id = 1") == token else { return false }
            try db.execute(sql: """
                INSERT OR REPLACE INTO footprintCityName (key, countryCode, city, timeZone) VALUES (?, ?, ?, ?)
                """, arguments: [key, name.countryCode, name.city, name.timeZoneIdentifier])
            let chosen = try String.fetchOne(db, sql: """
                SELECT decision FROM footprintVisit WHERE manual = 1 AND countryCode = ? AND city = ? ORDER BY decision = 'visited' DESC LIMIT 1
                """, arguments: [name.countryCode, name.city])
            try db.execute(sql: """
                UPDATE footprintVisit SET countryCode = ?, city = ?, timeZone = ?,
                decision = CASE WHEN manual = 1 THEN decision WHEN ? IS NOT NULL THEN ? WHEN hasStay = 1 THEN 'visited' ELSE 'transit' END,
                manual = manual OR ? IS NOT NULL
                WHERE geocodeKey = ?
                """, arguments: [name.countryCode, name.city, name.timeZoneIdentifier, chosen, chosen, chosen, key])
            return true
        }
    }

    public func decideVisits(countryCode: String, city: String, decision: FootprintVisit.Decision) throws {
        guard decision == .visited || decision == .transit else { return }
        try writer.write { db in
            try db.execute(sql: """
                UPDATE footprintVisit SET decision = ?, manual = 1 WHERE countryCode = ? AND city = ? AND decision IN ('visited', 'transit')
                """, arguments: [decision.rawValue, countryCode, city])
        }
    }
}
