import Foundation

public enum FootprintNights {
    public struct Place: Hashable, Sendable {
        public var center: GeoPoint
        public var nights: Int
        public var first: Date
        public var last: Date
        public var settledAt: Date?
    }

    public static func places(_ points: [TrackPoint], timeZone: TimeZone, radius: Double = 150) -> [Place] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var clusters = FootprintClusterIndex(radius: radius)
        var nights: [Int: Set<Date>] = [:]
        for point in points where FootprintActivityDetector.reliable(point) && calendar.component(.hour, from: point.at) < 5 {
            let evening = calendar.startOfDay(for: point.at.addingTimeInterval(-12 * 3_600))
            nights[clusters.cluster(point.point), default: []].insert(evening)
        }
        return nights.compactMap { cluster, dates -> Place? in
            let sorted = dates.sorted()
            guard let first = sorted.first, let last = sorted.last else { return nil }
            let settled = sorted.first { date in calendar.date(byAdding: .day, value: 1, to: date).map(dates.contains) ?? false }
            return Place(center: clusters.centers[cluster], nights: sorted.count, first: first, last: last, settledAt: settled)
        }.sorted { $0.nights != $1.nights ? $0.nights > $1.nights : $0.first < $1.first }
    }

    public static func settledAt(near center: GeoPoint, radius: Double, in places: [Place]) -> Date? {
        places.filter { $0.center.meters(to: center) <= radius }.compactMap(\.settledAt).min()
    }

    public static func firstNight(near center: GeoPoint, radius: Double, in places: [Place]) -> Date? {
        places.filter { $0.center.meters(to: center) <= radius }.map(\.first).min()
    }
}
