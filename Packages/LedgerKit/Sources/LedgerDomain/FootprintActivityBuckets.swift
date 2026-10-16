import Foundation

struct FootprintActivityBuckets {
    struct Day {
        var first: Date
        var last: Date
        var samples: Int
        var activity = false
    }

    struct Region {
        var center: GeoPoint
        var days: [Day]
        var returns: [Date]
    }

    struct Visit {
        var region: Int
        var indices: Range<Int>
    }

    let regions: [Region]
    let activity: Set<Int>
    static let radius = 15_000.0

    init(points: [TrackPoint], runs: [FootprintActivityDetector.Run], moving: Set<Int>, input: FootprintAnalysisInput) throws {
        var clusters = FootprintClusterIndex(radius: Self.radius)
        var keys: [Int?] = [], stopped: Set<Int> = []
        for run in runs where run.stopped { stopped.formUnion(run.indices) }
        for (offset, point) in points.enumerated() {
            if offset.isMultiple(of: 4_096) { try Task.checkCancellation() }
            let fix = FootprintFix(point)
            let excluded = !FootprintActivityDetector.reliable(point) || input.contexts[fix] == .trip
                || input.trips.contains { $0.start <= point.at && point.at < $0.end }
                || input.corrections.contains { $0.scene == .trip && $0.contains(fix) }
            keys.append(excluded ? nil : clusters.cluster(point.point))
        }
        var visits: [Visit] = [], activity: Set<Int> = [], first = 0
        while first < points.count {
            var end = first + 1
            while end < points.count, keys[end] == keys[first], points[end].segmentID == points[end - 1].segmentID,
                  points[end].at.timeIntervalSince(points[end - 1].at) > 0,
                  points[end].at.timeIntervalSince(points[end - 1].at) <= 30 * 60 { end += 1 }
            if let region = keys[first] {
                let local = Self.localActivity(points, in: first..<end)
                    || (first..<end).contains { stopped.contains($0) || !moving.contains($0) }
                if local {
                    activity.formUnion(first..<end)
                    visits.append(Visit(region: region, indices: first..<end))
                }
            }
            first = end
        }
        var days: [Int: [Int: Day]] = [:]
        for offset in points.indices {
            guard let region = keys[offset] else { continue }
            let point = points[offset], day = Int(floor(point.at.timeIntervalSince1970 / 86_400))
            var value = days[region]?[day] ?? Day(first: point.at, last: point.at, samples: 0)
            value.last = point.at
            value.samples += 1
            value.activity = value.activity || activity.contains(offset)
            days[region, default: [:]][day] = value
        }
        var sequence: [Visit] = []
        for visit in visits {
            if let last = sequence.last, last.region == visit.region {
                sequence[sequence.count - 1].indices = last.indices.lowerBound..<visit.indices.upperBound
            } else { sequence.append(visit) }
        }
        var returns: [Int: [Date]] = [:]
        for index in sequence.indices.dropFirst().dropLast() {
            let before = sequence[index - 1], visit = sequence[index], after = sequence[index + 1]
            guard before.region == after.region,
                  points[after.indices.lowerBound].at.timeIntervalSince(points[before.indices.upperBound - 1].at) <= 7 * 86_400 else { continue }
            let date = points[visit.indices.lowerBound].at
            let base = days[before.region, default: [:]].values.filter { $0.activity && abs($0.first.timeIntervalSince(date)) <= 60 * 86_400 }
            guard base.count >= 10, FootprintPresence.weeks(Array(base)).count >= 4 else { continue }
            returns[visit.region, default: []].append(date)
        }
        self.activity = activity
        regions = days.keys.sorted().compactMap { key in
            let observations = days[key, default: [:]].values.sorted { $0.first < $1.first }
            guard observations.count >= 4 else { return nil }
            return Region(center: clusters.centers[key], days: observations, returns: returns[key] ?? [])
        }
    }

    static func localActivity(_ points: [TrackPoint], in range: Range<Int>) -> Bool {
        var first = range.lowerBound
        for index in range {
            if points[first].point.meters(to: points[index].point) > 5_000 { first = index }
            if points[index].at.timeIntervalSince(points[first].at) >= 30 * 60 { return true }
        }
        return false
    }
}
