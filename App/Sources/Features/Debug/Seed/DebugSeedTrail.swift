import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

enum DebugSeedTrail {
    static func seedIfEmpty(_ store: LedgerStore, footprintFolder: URL) {
        guard let ledger = try? store.writer.read({ try Ledger.filter(Column("name") == "日本旅行 2026.09" && Column("deletedAt") == nil).fetchOne($0) }),
              let start = ledger.startsOn, let shift = LocalClock.days(from: "2026-11-20", to: LocalClock.adding(days: 1, to: start) ?? start),
              let footprint = try? FootprintStore.onDisk(at: footprintFolder.appending(path: "footprint.sqlite")) else { return }
        let points = KyotoTrailSample.trip.points.map {
            TrackPoint(at: $0.at.addingTimeInterval(TimeInterval(shift * 86_400)), latitude: $0.latitude, longitude: $0.longitude, accuracy: $0.accuracy, source: $0.source)
        }
        guard let first = points.first, let last = points.last,
              (try? footprint.hasPoints(in: [DateInterval(start: first.at, end: last.at)])) == false else { return }
        try? footprint.append(points)
    }
}
