import Foundation
import GRDB
import LedgerDomain

public struct FootprintStats: Hashable, Sendable {
    public var points: Int
    public var first: Date?

    public init(points: Int, first: Date?) {
        self.points = points
        self.first = first
    }
}

extension FootprintStore {
    public func stats() throws -> FootprintStats {
        try writer.read { db in
            let row = try Row.fetchOne(db, sql: "SELECT count(*) AS n, min(t) AS first FROM trackPoint")
            return FootprintStats(points: row?["n"] ?? 0, first: (row?["first"] as Double?).map(Date.init(timeIntervalSince1970:)))
        }
    }

    public func days(in timeZone: TimeZone) throws -> Set<String> {
        let times = try writer.read { try Double.fetchAll($0, sql: "SELECT t FROM trackPoint") }
        return Set(times.map { LocalClock.string(Date(timeIntervalSince1970: $0), in: timeZone) })
    }

    @discardableResult
    public func simplify(in interval: DateInterval, tolerance: Double) throws -> Int {
        let doomed = try writer.read { try Self.removable($0, in: interval, tolerance: tolerance) }
        for chunk in stride(from: 0, to: doomed.count, by: 500) {
            let ids = Array(doomed[chunk..<min(chunk + 500, doomed.count)])
            try writer.write { db in
                try db.execute(sql: "DELETE FROM trackPoint WHERE rowid IN (\(ids.map { _ in "?" }.joined(separator: ",")))", arguments: StatementArguments(ids))
            }
        }
        return doomed.count
    }

    public func compressionPreview(tolerance: Double) throws -> Int {
        try writer.read { try Self.removable($0, in: DateInterval(start: .distantPast, end: .distantFuture), tolerance: tolerance).count }
    }

    public func vacuum() throws {
        try writer.vacuum()
        try writer.writeWithoutTransaction { try $0.checkpoint(.truncate) }
    }

    public func append(batches: [[TrackPoint]], progress: (Double) -> Void) throws {
        let total = batches.reduce(0) { $0 + $1.count }
        guard total > 0 else { return progress(1) }
        var done = 0
        for batch in batches {
            try appendImported(batch)
            done += batch.count
            progress(Double(done) / Double(total))
        }
    }

    private func appendImported(_ points: [TrackPoint]) throws {
        try writer.write { db in
            for point in points {
                let update: StatementArguments = [point.segmentID, point.at.timeIntervalSince1970, point.latitude, point.longitude]
                try db.execute(sql: "UPDATE trackPoint SET segmentID = coalesce(segmentID, ?) WHERE source = 'imported' AND t = ? AND latitude = ? AND longitude = ?",
                               arguments: update)
                let insert: StatementArguments = [point.at.timeIntervalSince1970, point.latitude, point.longitude, point.accuracy,
                                                   point.source.rawValue, point.segmentID, point.at.timeIntervalSince1970, point.latitude, point.longitude]
                try db.execute(sql: """
                    INSERT INTO trackPoint (t, latitude, longitude, accuracy, source, segmentID)
                    SELECT ?, ?, ?, ?, ?, ? WHERE NOT EXISTS (SELECT 1 FROM trackPoint WHERE t = ? AND latitude = ? AND longitude = ?)
                    """, arguments: insert)
            }
        }
    }

    private static let longestThinnedGap: TimeInterval = 600

    private static func removable(_ db: Database, in interval: DateInterval, tolerance: Double) throws -> [Int64] {
        let rows = try Row.fetchAll(db, sql: "SELECT rowid AS id, t, latitude, longitude, source, segmentID FROM trackPoint WHERE t >= ? AND t < ? ORDER BY t",
                                    arguments: [interval.start.timeIntervalSince1970, interval.end.timeIntervalSince1970])
        var doomed: [Int64] = []
        var run: [Row] = []
        func flush() {
            let points = run.map { GeoPoint(latitude: $0["latitude"], longitude: $0["longitude"]) }
            let kept = Set(LifetimeTrack.kept(points, tolerance: tolerance))
            var lastKept = -Double.infinity
            for (index, row) in run.enumerated() {
                let time: Double = row["t"]
                let next: Double = index + 1 < run.count ? run[index + 1]["t"] : time
                if kept.contains(index) || row["source"] == TrackSource.visit.rawValue || next - lastKept > Self.longestThinnedGap {
                    lastKept = time
                } else {
                    doomed.append(row["id"])
                }
            }
            run = []
        }
        for row in rows {
            if let last = run.last, (row["t"] as Double) - (last["t"] as Double) > LifetimeTrack.gap || (row["segmentID"] as String?) != (last["segmentID"] as String?) { flush() }
            run.append(row)
        }
        flush()
        return doomed
    }
}
