import Foundation

public struct FootprintInsights: Hashable, Sendable {
    public enum DayKind: Hashable, Sendable { case trip, everyday, uncertain }
    public enum Bucket: String, Hashable, Sendable, CaseIterable { case home, work, trips, elsewhere }

    public struct Edge: Hashable, Sendable {
        public var point: GeoPoint
        public var value: Double
        public var at: Date
    }

    public struct LongestDay: Hashable, Sendable {
        public var date: String
        public var meters: Double
        public var center: GeoPoint?
    }

    public static let gapCap: TimeInterval = 12 * 3_600

    public var meters: Double = 0
    public var days: [String: DayKind] = [:]
    public var time: [Bucket: TimeInterval] = [:]
    public var sceneTime: [FootprintScene: TimeInterval] = [:]
    public var roleTime: [FootprintRole: TimeInterval] = [:]
    public var legacyPoints = 0
    public var firsts: [LifetimeCity] = []
    public var cities = 0
    public var countries = 0
    public var northernmost: Edge?
    public var southernmost: Edge?
    public var farthest: Edge?
    public var longestDay: LongestDay?

    public init() {}

    public static func make(points: [TrackPoint], trips: [DateInterval], places: [FrequentPlace], cities: [LifetimeCity],
                            range: DateInterval, timeZone: TimeZone, assessments: [FootprintAssessment] = []) -> FootprintInsights {
        var insights = FootprintInsights()
        let points = points.filter { range.start <= $0.at && $0.at < range.end }
        let confirmed = places.filter { $0.state == .confirmed }
        let home = confirmed.last { $0.isHome(at: min(range.end, .now)) } ?? confirmed.last { $0.kind == .home }
        let inTrip = points.map { point in trips.contains { $0.start <= point.at && point.at < $0.end } }
        let classified = Dictionary(assessments.map { ($0.fix, $0) }, uniquingKeysWith: { first, _ in first })
        for assessment in assessments where assessment.fix.at < range.end
            && (assessment.fix.at >= range.start || assessment.fix.at.addingTimeInterval(assessment.staySeconds) > range.start) {
            insights.record(assessment, range: range, timeZone: timeZone)
        }
        var dayMeters: [String: Double] = [:]
        var dayStart: [String: GeoPoint] = [:]
        for (index, point) in points.enumerated() {
            let date = LocalClock.string(point.at, in: timeZone)
            let assessment = classified[FootprintFix(point)]
            if assessment == nil { insights.legacyPoints += 1; insights.recordDay(date, kind: inTrip[index] ? .trip : .everyday) }
            insights.northernmost = pick(insights.northernmost, point, point.latitude, >)
            insights.southernmost = pick(insights.southernmost, point, point.latitude, <)
            if let home { insights.farthest = pick(insights.farthest, point, home.center.meters(to: point.point), >) }
            guard index + 1 < points.count else { continue }
            let next = points[index + 1]
            let gap = next.at.timeIntervalSince(point.at)
            if assessment == nil && gap > 0 && (point.source != .imported || (gap <= gapCap && point.segmentID == next.segmentID)) {
                insights.time[bucket(point, trip: inTrip[index], places: confirmed), default: 0] += min(gap, gapCap)
            }
            guard gap <= LifetimeTrack.gap, point.segmentID == next.segmentID else { continue }
            let meters = point.point.meters(to: next.point)
            insights.meters += meters
            if LocalClock.string(next.at, in: timeZone) == date {
                dayMeters[date, default: 0] += meters
                if dayStart[date] == nil { dayStart[date] = point.point }
            }
        }
        if let (date, meters) = dayMeters.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }) {
            insights.longestDay = LongestDay(date: date, meters: meters, center: dayStart[date])
        }
        let visited = cities.filter { $0.overlaps(range) }
        insights.cities = visited.count
        insights.countries = Set(visited.map(\.countryCode)).count
        insights.firsts = cities.filter { range.start <= $0.firstAt && $0.firstAt < range.end }.sorted { $0.firstAt < $1.firstAt }
        return insights
    }

    private mutating func recordDay(_ date: String, kind: DayKind) {
        let rank: [DayKind: Int] = [.everyday: 0, .uncertain: 1, .trip: 2]
        if (rank[kind] ?? 0) > (days[date].flatMap { rank[$0] } ?? -1) { days[date] = kind }
    }

    private mutating func record(_ assessment: FootprintAssessment, range: DateInterval, timeZone: TimeZone) {
        let kind: DayKind = switch assessment.scene { case .everyday: .everyday; case .trip: .trip; case .uncertain: .uncertain }
        let start = max(range.start, assessment.fix.at)
        recordDay(LocalClock.string(start, in: timeZone), kind: kind)
        let end = min(range.end, assessment.fix.at.addingTimeInterval(max(0, assessment.staySeconds)))
        let seconds = max(0, end.timeIntervalSince(start))
        if seconds > 0 {
            sceneTime[assessment.scene, default: 0] += seconds
            roleTime[assessment.role, default: 0] += seconds
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            var day = calendar.startOfDay(for: start)
            while let next = calendar.date(byAdding: .day, value: 1, to: day), next < end {
                recordDay(LocalClock.string(next, in: timeZone), kind: kind)
                day = next
            }
        }
    }

    private static func bucket(_ point: TrackPoint, trip: Bool, places: [FrequentPlace]) -> Bucket {
        if trip { return .trips }
        switch places.first(where: { $0.contains(point.point) && ($0.kind != .home || $0.isHome(at: point.at)) })?.kind {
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
