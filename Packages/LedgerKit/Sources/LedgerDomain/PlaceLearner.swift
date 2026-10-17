import Foundation

public struct Stay: Hashable, Sendable {
    public var arrivedAt: Date
    public var departedAt: Date
    public var center: GeoPoint
    public var accuracy: Double

    public init(arrivedAt: Date, departedAt: Date, center: GeoPoint, accuracy: Double) {
        self.arrivedAt = arrivedAt
        self.departedAt = departedAt
        self.center = center
        self.accuracy = accuracy
    }

    var duration: TimeInterval { departedAt.timeIntervalSince(arrivedAt) }
}

public enum PlaceLearner {
    public static let lookback: TimeInterval = 14 * 86_400
    public static let clusterDistance: Double = 150
    public static let knownMargin: Double = 50
    public static let maxPending = 3
    static let radiusRange = 100.0...250.0
    static let longStay: TimeInterval = 2 * 3_600

    public static func suggest(stays: [Stay], places: [FrequentPlace], tripIntervals: [DateInterval], timeZone: TimeZone, now: Date) -> [FrequentPlace] {
        let room = maxPending - places.filter { $0.state == .suggested }.count
        guard room > 0 else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let recent = stays.filter { stay in
            stay.departedAt > now.addingTimeInterval(-lookback) && stay.duration > 0
                && !tripIntervals.contains { $0.intersects(DateInterval(start: stay.arrivedAt, end: stay.departedAt)) }
        }
        var homeTaken = places.contains { $0.state != .dismissed && $0.isHome(at: now) }
        var found: [FrequentPlace] = []
        for cluster in clusters(recent.sorted { $0.arrivedAt < $1.arrivedAt }).sorted(by: { $0.dwell > $1.dwell }) {
            guard found.count < room else { break }
            let center = cluster.center
            guard !places.contains(where: { $0.center.meters(to: center) <= $0.radius + knownMargin }) else { continue }
            let nights = cluster.stays.filter { spansNight($0, calendar) }.count
            let longDays = Set(cluster.stays.filter { $0.duration >= longStay }.map { calendar.startOfDay(for: $0.arrivedAt) }).count
            guard nights >= 3 || longDays >= 5 else { continue }
            let kind: FrequentPlace.Kind
            if nights >= 3 {
                kind = homeTaken ? .other : .home
                homeTaken = true
            } else {
                kind = workdays(cluster.stays, calendar) >= 5 ? .work : .other
            }
            let spread = cluster.stays.map { $0.center.meters(to: center) + $0.accuracy }.max() ?? 0
            let radius = min(max(spread, radiusRange.lowerBound), radiusRange.upperBound)
            found.append(FrequentPlace(id: EntityID(), kind: kind, name: nil, center: center, radius: radius, origin: .learned, state: .suggested, createdAt: now))
        }
        return found
    }

    private struct Cluster {
        var stays: [Stay]
        var center: GeoPoint {
            let count = Double(stays.count)
            return GeoPoint(latitude: stays.map(\.center.latitude).reduce(0, +) / count, longitude: stays.map(\.center.longitude).reduce(0, +) / count)
        }
        var dwell: TimeInterval { stays.map(\.duration).reduce(0, +) }
    }

    private static func clusters(_ stays: [Stay]) -> [Cluster] {
        var clusters: [Cluster] = []
        for stay in stays {
            if let index = clusters.firstIndex(where: { $0.center.meters(to: stay.center) <= clusterDistance }) {
                clusters[index].stays.append(stay)
            } else {
                clusters.append(Cluster(stays: [stay]))
            }
        }
        return clusters
    }

    private static func spansNight(_ stay: Stay, _ calendar: Calendar) -> Bool {
        var day = calendar.startOfDay(for: stay.arrivedAt)
        while day < stay.departedAt {
            if let three = calendar.date(byAdding: .hour, value: 3, to: day), three >= stay.arrivedAt, three < stay.departedAt { return true }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return false }
            day = next
        }
        return false
    }

    private static func workdays(_ stays: [Stay], _ calendar: Calendar) -> Int {
        let days = stays.compactMap { stay -> Date? in
            let day = calendar.startOfDay(for: stay.arrivedAt)
            guard !calendar.isDateInWeekend(day), let start = calendar.date(byAdding: .hour, value: 10, to: day),
                  let end = calendar.date(byAdding: .hour, value: 16, to: day),
                  let overlap = DateInterval(start: start, end: end).intersection(with: DateInterval(start: stay.arrivedAt, end: stay.departedAt)),
                  overlap.duration >= longStay else { return nil }
            return day
        }
        return Set(days).count
    }
}
