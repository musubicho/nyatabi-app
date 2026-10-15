import Foundation

public struct TrackSegment: Hashable, Sendable {
    public var trip: Bool
    public var points: [GeoPoint]

    public init(trip: Bool, points: [GeoPoint]) {
        self.trip = trip
        self.points = points
    }
}

public enum LifetimeTrack {
    public static let gap: TimeInterval = 6 * 3_600

    public static func segments(_ points: [TrackPoint], trips: [DateInterval]) -> [TrackSegment] {
        var segments: [TrackSegment] = []
        var previous: Date?
        var previousSegment: String?
        for point in points {
            let trip = trips.contains { $0.start <= point.at && point.at < $0.end }
            if let last = segments.last, last.trip == trip, let previous, point.at.timeIntervalSince(previous) <= gap, point.segmentID == previousSegment {
                segments[segments.count - 1].points.append(point.point)
            } else {
                segments.append(TrackSegment(trip: trip, points: [point.point]))
            }
            previous = point.at
            previousSegment = point.segmentID
        }
        return segments
    }

    public static func distance(_ segments: [TrackSegment]) -> Double {
        segments.reduce(0) { total, segment in total + zip(segment.points, segment.points.dropFirst()).reduce(0) { $0 + $1.0.meters(to: $1.1) } }
    }

    public static func simplify(_ segments: [TrackSegment], budget: Int) -> [TrackSegment] {
        var tolerance = 1.0
        var result = segments
        while result.map(\.points.count).reduce(0, +) > budget, tolerance < 1_000_000 {
            result = segments.map { TrackSegment(trip: $0.trip, points: simplify($0.points, tolerance: tolerance)) }
            tolerance *= 2
        }
        return result
    }

    public static func simplify(_ points: [GeoPoint], tolerance: Double) -> [GeoPoint] {
        kept(points, tolerance: tolerance).map { points[$0] }
    }

    public static func kept(_ points: [GeoPoint], tolerance: Double) -> [Int] {
        guard points.count > 2, let origin = points.first else { return Array(points.indices) }
        let metersPerDegree = 111_195.0
        let scale = cos(origin.latitude * .pi / 180)
        let flat = points.map { SIMD2(($0.longitude - origin.longitude) * metersPerDegree * scale, ($0.latitude - origin.latitude) * metersPerDegree) }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (start, end) = stack.popLast() {
            guard end - start > 1 else { continue }
            var farthest = start, distance = 0.0
            for index in (start + 1)..<end {
                let candidate = offset(flat[index], from: flat[start], to: flat[end])
                if candidate > distance { farthest = index; distance = candidate }
            }
            guard distance > tolerance else { continue }
            keep[farthest] = true
            stack.append((start, farthest))
            stack.append((farthest, end))
        }
        return points.indices.filter { keep[$0] }
    }

    private static func offset(_ point: SIMD2<Double>, from start: SIMD2<Double>, to end: SIMD2<Double>) -> Double {
        let line = end - start
        let length = (line * line).sum().squareRoot()
        guard length > 0 else { let delta = point - start; return (delta * delta).sum().squareRoot() }
        return abs(line.x * (point.y - start.y) - line.y * (point.x - start.x)) / length
    }
}
