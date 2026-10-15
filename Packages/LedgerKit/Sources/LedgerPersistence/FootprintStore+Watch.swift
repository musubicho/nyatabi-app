import Foundation
import GRDB
import LedgerDomain

extension FootprintStore {
    @discardableResult
    public func appendWatchRecording(_ points: [TrackPoint], batchID: String, recordingID: String, ledgerID: EntityID?, startedAt: Date) throws -> Bool {
        try writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO watchBatch (id) VALUES (?)", arguments: [batchID])
            guard db.changesCount > 0 else { return false }
            let cutoff = try Double.fetchOne(db, sql: "SELECT clearedAt FROM watchImportState WHERE id = 1") ?? -Double.infinity
            let accepted = points.filter { $0.at >= startedAt && $0.at.timeIntervalSince1970 >= cutoff }
            for point in accepted {
                try db.execute(sql: "INSERT OR IGNORE INTO trackPoint (t, latitude, longitude, accuracy, source) VALUES (?, ?, ?, ?, ?)",
                               arguments: [point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy, TrackSource.watch.rawValue])
            }
            if let first = accepted.map(\.at).min(), let last = accepted.map(\.at).max() {
                try db.execute(sql: """
                    INSERT INTO watchRecording (id, ledgerId, startsAt, lastAt) VALUES (?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET startsAt = min(startsAt, excluded.startsAt), lastAt = max(lastAt, excluded.lastAt)
                    """, arguments: [recordingID, ledgerID?.rawValue, first.timeIntervalSince1970, last.timeIntervalSince1970])
            }
            return true
        }
    }

    @discardableResult
    public func appendWatchCheckIn(id: String, ledgerID: EntityID?, name: String?, point: TrackPoint) throws -> Bool {
        try writer.write { db in
            let receipt = "checkin:\(id)"
            try db.execute(sql: "INSERT OR IGNORE INTO watchBatch (id) VALUES (?)", arguments: [receipt])
            guard db.changesCount > 0 else { return false }
            let cutoff = try Double.fetchOne(db, sql: "SELECT clearedAt FROM watchImportState WHERE id = 1") ?? -Double.infinity
            guard point.at.timeIntervalSince1970 >= cutoff else { return false }
            try db.execute(sql: """
                INSERT OR IGNORE INTO watchCheckIn (id, ledgerId, name, t, latitude, longitude, accuracy) VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [id, ledgerID?.rawValue, name, point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy])
            try db.execute(sql: "INSERT OR IGNORE INTO trackPoint (t, latitude, longitude, accuracy, source) VALUES (?, ?, ?, ?, ?)",
                           arguments: [point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy, TrackSource.watch.rawValue])
            return true
        }
    }

    public func watchIntervals(ledgerID: EntityID) throws -> [DateInterval] {
        try writer.read { db in
            let recordings = try Row.fetchAll(db, sql: "SELECT startsAt, lastAt FROM watchRecording WHERE ledgerId = ?", arguments: [ledgerID.rawValue])
            let checkIns = try Double.fetchAll(db, sql: "SELECT t FROM watchCheckIn WHERE ledgerId = ?", arguments: [ledgerID.rawValue])
            return recordings.map {
                DateInterval(start: Date(timeIntervalSince1970: $0["startsAt"]), end: Date(timeIntervalSince1970: $0["lastAt"] + 0.001))
            } + checkIns.map { DateInterval(start: Date(timeIntervalSince1970: $0), duration: 0.001) }
        }
    }

    public func watchCheckIns(ledgerID: EntityID? = nil) throws -> [TrackWaypoint] {
        try writer.read { db in
            let filter = ledgerID == nil ? "" : "WHERE ledgerId = ?"
            let arguments: StatementArguments = ledgerID.map { [$0.rawValue] } ?? []
            return try Row.fetchAll(db, sql: "SELECT * FROM watchCheckIn \(filter) ORDER BY t", arguments: arguments).map { row in
                TrackWaypoint(kind: .checkIn, name: row["name"] ?? String(localized: "Watch Check-in", bundle: .module),
                              at: Date(timeIntervalSince1970: row["t"]), latitude: row["latitude"], longitude: row["longitude"])
            }
        }
    }
}
