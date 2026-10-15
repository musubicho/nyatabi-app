import Foundation

public struct FootprintInsights: Hashable, Sendable {
    public enum DayKind: Hashable, Sendable { case trip, everyday, unclassified }
    public enum Bucket: String, Hashable, Sendable, CaseIterable { case home, work, trips, elsewhere }

    public struct Edge: Hashable, Sendable {
        public var point: GeoPoint
        public var value: Double
        public var at: Date
    }

    public struct LongestDay: Hashable, Sendable {
        public var date: String
        public var meters: Double
    }

    public static let gapCap: TimeInterval = 12 * 3_600

    public var meters: Double = 0
    public var days: [String: DayKind] = [:]
    public var time: [Bucket: TimeInterval] = [:]
    public var firsts: [LifetimeCity] = []
    public var cities = 0
    public var countries = 0
    public var northernmost: Edge?
    public var southernmost: Edge?
    public var farthest: Edge?
    public var longestDay: LongestDay?

    public init() {}

    public static func make(points: [TrackPoint], trips: [DateInterval], places: [FrequentPlace], cities: [LifetimeCity],
                            range: DateInterval, timeZone: TimeZone) -> FootprintInsights {
        var insights = FootprintInsights()
        let points = points.filter { range.start <= $0.at && $0.at < range.end }
        let confirmed = places.filter { $0.state == .confirmed }
        let home = confirmed.first { $0.kind == .home }
        let inTrip = points.map { point in trips.contains { $0.start <= point.at && point.at < $0.end } }
        var dayMeters: [String: Double] = [:]
        for (index, point) in points.enumerated() {
            let date = LocalClock.string(point.at, in: timeZone)
            let kind: DayKind = inTrip[index] ? .trip : point.source == .imported ? .unclassified : .everyday
            if insights.days[date] == nil || insights.days[date] == .unclassified || kind == .trip { insights.days[date] = kind }
            insights.northernmost = pick(insights.northernmost, point, point.latitude, >)
            insights.southernmost = pick(insights.southernmost, point, point.latitude, <)
            if let home { insights.farthest = pick(insights.farthest, point, home.center.meters(to: point.point), >) }
            guard index + 1 < points.count else { continue }
            let next = points[index + 1]
            let gap = next.at.timeIntervalSince(point.at)
            if point.source != .imported || inTrip[index] || confirmed.contains(where: { $0.contains(point.point) }) {
                insights.time[bucket(point, trip: inTrip[index], places: confirmed), default: 0] += min(gap, gapCap)
            }
            guard gap <= LifetimeTrack.gap, point.segmentID == next.segmentID else { continue }
            let meters = point.point.meters(to: next.point)
            insights.meters += meters
            if LocalClock.string(next.at, in: timeZone) == date { dayMeters[date, default: 0] += meters }
        }
        if let (date, meters) = dayMeters.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) {
            insights.longestDay = LongestDay(date: date, meters: meters)
        }
        let visited = cities.filter { $0.overlaps(range) }
        insights.cities = visited.count
        insights.countries = Set(visited.map(\.countryCode)).count
        insights.firsts = cities.filter { range.start <= $0.firstAt && $0.firstAt < range.end }.sorted { $0.firstAt < $1.firstAt }
        return insights
    }

    private static func bucket(_ point: TrackPoint, trip: Bool, places: [FrequentPlace]) -> Bucket {
        if trip { return .trips }
        switch places.first(where: { $0.contains(point.point) })?.kind {
        case .home: return .home
        case .work: return .work
        default: return .elsewhere
        }
    }

    private static func pick(_ current: Edge?, _ point: TrackPoint, _ value: Double, _ better: (Double, Double) -> Bool) -> Edge {
        guard let current, !better(value, current.value) else { return Edge(point: point.point, value: value, at: point.at) }
        return current
    }
}
