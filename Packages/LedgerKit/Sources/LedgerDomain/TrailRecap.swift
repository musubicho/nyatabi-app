import Foundation

public struct TrailStay: Hashable, Sendable {
    public var points: ClosedRange<Int>
    public var start: Date
    public var end: Date
    public var latitude: Double
    public var longitude: Double

    public var duration: TimeInterval { end.timeIntervalSince(start) }
}

public enum TrailEntry: Hashable, Sendable {
    case stay(TrailStay)
    case move(points: ClosedRange<Int>, start: Date, end: Date, meters: Double)
    case gap(start: Date, end: Date, meters: Double)

    public var start: Date {
        switch self {
        case .stay(let stay): stay.start
        case .move(_, let start, _, _), .gap(let start, _, _): start
        }
    }

    public var end: Date {
        switch self {
        case .stay(let stay): stay.end
        case .move(_, _, let end, _), .gap(_, let end, _): end
        }
    }
}

public struct TrailDay: Hashable, Sendable {
    public var date: String
    public var points: Range<Int>
    public var meters: Double
}

public enum TrailRecap {
    public static let stayRadius: Double = 200
    public static let minimumStay: TimeInterval = 15 * 60
    public static let gapTime: TimeInterval = 30 * 60
    public static let jumpDistance: Double = 50_000

    public static func meters(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        TrackPoint.haversine(a, b)
    }

    // A long silence alone is not a break: saver tracks go quiet whenever the phone sits still.
    public static func isBreak(_ a: TrackPoint, _ b: TrackPoint) -> Bool {
        if a.segmentID != b.segmentID { return true }
        let meters = meters(a, b)
        return meters > jumpDistance || (b.at.timeIntervalSince(a.at) > gapTime && meters > 1_000)
    }

    public static func segments(_ points: [TrackPoint], in range: Range<Int>? = nil) -> [Range<Int>] {
        let range = range ?? points.indices
        guard !range.isEmpty else { return [] }
        var segments: [Range<Int>] = []
        var start = range.lowerBound
        for index in range.dropFirst() where isBreak(points[index - 1], points[index]) {
            segments.append(start..<index)
            start = index
        }
        segments.append(start..<range.upperBound)
        return segments
    }

    public static func movedMeters(_ points: [TrackPoint]) -> Double {
        segments(points).reduce(0) { $0 + TrackPoint.distance(Array(points[$1])) }
    }

    public static func days(_ points: [TrackPoint], in zone: TimeZone) -> [TrailDay] {
        var days: [TrailDay] = []
        for index in points.indices {
            let date = LocalClock.string(points[index].at, in: zone)
            if let last = days.last, last.date == date {
                days[days.count - 1].points = last.points.lowerBound..<(index + 1)
                days[days.count - 1].meters += meters(points[index - 1], points[index])
            } else {
                days.append(TrailDay(date: date, points: index..<(index + 1), meters: 0))
            }
        }
        return days
    }

    public static func stays(_ points: [TrackPoint], in range: Range<Int>) -> [TrailStay] {
        var stays: [TrailStay] = []
        var index = range.lowerBound
        while index < range.upperBound {
            var last = index
            while last + 1 < range.upperBound, meters(points[index], points[last + 1]) <= stayRadius { last += 1 }
            if points[last].at.timeIntervalSince(points[index].at) >= minimumStay {
                let cluster = points[index...last]
                let count = Double(cluster.count)
                stays.append(TrailStay(points: index...last, start: points[index].at, end: points[last].at,
                                       latitude: cluster.reduce(0) { $0 + $1.latitude } / count,
                                       longitude: cluster.reduce(0) { $0 + $1.longitude } / count))
                index = last + 1
            } else {
                index += 1
            }
        }
        return stays
    }

    public static func entries(_ points: [TrackPoint], in range: Range<Int>? = nil) -> [TrailEntry] {
        let range = range ?? points.indices
        guard !range.isEmpty else { return [] }
        let stays = stays(points, in: range)
        var entries: [TrailEntry] = []
        var from = range.lowerBound
        for stay in stays + [nil] {
            let to = stay?.points.lowerBound ?? range.upperBound - 1
            entries += movement(points, from: from, to: to)
            if let stay {
                entries.append(.stay(stay))
                from = stay.points.upperBound
            }
        }
        return entries
    }

    private static func movement(_ points: [TrackPoint], from: Int, to: Int) -> [TrailEntry] {
        guard to > from else { return [] }
        var entries: [TrailEntry] = []
        var start = from
        func close(_ end: Int) {
            guard end > start else { return }
            let distance = zip(points[start..<end], points[(start + 1)...end]).reduce(0) { $0 + meters($1.0, $1.1) }
            if distance >= 50 { entries.append(.move(points: start...end, start: points[start].at, end: points[end].at, meters: distance)) }
        }
        for index in from..<to where isBreak(points[index], points[index + 1]) {
            close(index)
            entries.append(.gap(start: points[index].at, end: points[index + 1].at, meters: meters(points[index], points[index + 1])))
            start = index + 1
        }
        close(to)
        return entries
    }
}
