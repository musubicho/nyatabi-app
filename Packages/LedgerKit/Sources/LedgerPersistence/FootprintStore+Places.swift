import Foundation
import GRDB
import LedgerDomain

extension FootprintStore {
    public func places() throws -> [FrequentPlace] {
        try writer.read { db in
            let periods = try Self.periods(db)
            return try Row.fetchAll(db, sql: "SELECT * FROM place ORDER BY createdAt, id").compactMap { row in
                guard let kind = FrequentPlace.Kind(rawValue: row["kind"]), let origin = FrequentPlace.Origin(rawValue: row["origin"]),
                      let state = FrequentPlace.State(rawValue: row["state"]) else { return nil }
                return FrequentPlace(id: EntityID(rawValue: row["id"]), kind: kind, name: row["name"], center: GeoPoint(latitude: row["latitude"], longitude: row["longitude"]),
                                     radius: row["radius"], origin: origin, state: state, createdAt: Date(timeIntervalSince1970: row["createdAt"]),
                                     periods: periods[row["id"]] ?? [])
            }
        }
    }

    public func savePlace(_ place: FrequentPlace) throws {
        try writer.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO place (id, kind, name, latitude, longitude, radius, origin, state, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [place.id.rawValue, place.kind.rawValue, place.name, place.center.latitude, place.center.longitude, place.radius,
                                 place.origin.rawValue, place.state.rawValue, place.createdAt.timeIntervalSince1970])
            try Self.savePeriods(db, of: place)
        }
    }

    public func deletePlace(id: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM homePeriod WHERE placeId = ?", arguments: [id.rawValue])
            try db.execute(sql: "DELETE FROM place WHERE id = ?", arguments: [id.rawValue])
        }
    }

    public func appendStay(_ stay: Stay) throws {
        try writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO stay (arrivedAt, departedAt, latitude, longitude, accuracy) VALUES (?, ?, ?, ?, ?)",
                           arguments: [stay.arrivedAt.timeIntervalSince1970, stay.departedAt.timeIntervalSince1970, stay.center.latitude, stay.center.longitude, stay.accuracy])
        }
    }

    public func stays(since date: Date) throws -> [Stay] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM stay WHERE departedAt >= ? ORDER BY arrivedAt", arguments: [date.timeIntervalSince1970]).map { row in
                Stay(arrivedAt: Date(timeIntervalSince1970: row["arrivedAt"]), departedAt: Date(timeIntervalSince1970: row["departedAt"]),
                     center: GeoPoint(latitude: row["latitude"], longitude: row["longitude"]), accuracy: row["accuracy"])
            }
        }
    }

    public func pruneStays(before date: Date) throws {
        try writer.write { try $0.execute(sql: "DELETE FROM stay WHERE departedAt < ?", arguments: [date.timeIntervalSince1970]) }
    }

    public func recordCity(countryCode: String, city: String, at date: Date, point: GeoPoint, timeZoneIdentifier: String? = nil) throws {
        let latitude = (point.latitude * 100).rounded() / 100, longitude = (point.longitude * 100).rounded() / 100
        try writer.write { db in
            try db.execute(sql: """
                INSERT OR IGNORE INTO footprintVisit (id, startedAt, endedAt, latitude, longitude, hasStay, countryCode, city, timeZone, decision, manual)
                VALUES (?, ?, ?, ?, ?, 1, ?, ?, ?, 'visited', 1)
                """, arguments: ["check-in|\(countryCode)|\(city)|\(date.timeIntervalSince1970)", date.timeIntervalSince1970,
                                   date.timeIntervalSince1970, latitude, longitude, countryCode, city, timeZoneIdentifier])
        }
    }

    public func cities() throws -> [LifetimeCity] {
        let groups = Dictionary(grouping: try visits().filter { $0.decision == .visited }, by: { $0.cityID ?? "" })
        return groups.values.compactMap { visits -> LifetimeCity? in
            guard let first = visits.first, let country = first.countryCode, let name = first.city, let last = visits.map(\.endedAt).max() else { return nil }
            return LifetimeCity(countryCode: country, city: name, firstAt: first.startedAt, lastAt: last, center: first.center,
                                visits: visits.map { DateInterval(start: $0.startedAt, end: $0.endedAt) })
        }.sorted { $0.lastAt > $1.lastAt }
    }
}
