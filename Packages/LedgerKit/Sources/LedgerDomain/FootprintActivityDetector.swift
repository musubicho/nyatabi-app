import Foundation

enum FootprintActivityDetector {
    struct Run {
        var indices: Range<Int>
        var center: GeoPoint
        var start: Date
        var end: Date
        var stopped: Bool
        var trustedAccuracy: Bool
        var cluster = 0
    }

    static func runs(_ points: [TrackPoint], radius: Double, stays: [Stay]) throws -> [Run] {
        guard !points.isEmpty else { return [] }
        var result: [Run] = [], first = 0
        let explicit = Dictionary(grouping: stays, by: \.arrivedAt)
        func append(until end: Int) {
            let duration = points[end - 1].at.timeIntervalSince(points[first].at)
            // Older imports substituted 50 m for missing accuracy, so that value cannot establish overnight evidence.
            let trusted = points[first..<end].allSatisfy { $0.accuracy >= 0 && !($0.source == .imported && $0.accuracy == 50) }
            result.append(Run(indices: first..<end, center: points[first].point, start: points[first].at, end: points[end - 1].at,
                              stopped: end - first >= (trusted ? 2 : 3) && duration >= 20 * 60 && reliable(points[first]), trustedAccuracy: trusted))
        }
        for index in points.indices.dropFirst() {
            if index.isMultiple(of: 4_096) { try Task.checkCancellation() }
            let previous = points[index - 1], point = points[index]
            let gap = point.at.timeIntervalSince(previous.at)
            let recordedStay = explicit[previous.at]?.contains {
                $0.departedAt == point.at && $0.accuracy >= 0 && $0.accuracy <= radius
                    && $0.center.meters(to: previous.point) <= radius && $0.center.meters(to: point.point) <= radius
            } ?? false
            if gap <= 0 || (gap > 30 * 60 && !recordedStay) || point.segmentID != previous.segmentID
                || !reliable(point) || !reliable(previous) || points[first].point.meters(to: point.point) > radius {
                append(until: index)
                first = index
            }
        }
        append(until: points.count)
        return result
    }

    static func reliable(_ point: TrackPoint) -> Bool {
        ((point.accuracy >= 0 && point.accuracy <= 200) || (point.source == .imported && point.accuracy == -1))
            && point.latitude.isFinite && point.longitude.isFinite
    }

    static func moving(_ points: [TrackPoint]) -> Set<Int> {
        var result: Set<Int> = [], start = 0
        while start < points.count {
            var end = start + 1
            while end < points.count, reliable(points[end - 1]), reliable(points[end]),
                  points[end].segmentID == points[end - 1].segmentID,
                  points[end].at.timeIntervalSince(points[end - 1].at) > 0,
                  points[end].at.timeIntervalSince(points[end - 1].at) <= 30 * 60 { end += 1 }
            var left = start, right = start
            for index in start..<end {
                while left < index, points[index].at.timeIntervalSince(points[left].at) > 5 * 60 { left += 1 }
                while right + 1 < end, points[right + 1].at.timeIntervalSince(points[index].at) <= 5 * 60 { right += 1 }
                if [left, right].contains(where: { other in
                    let gap = abs(points[index].at.timeIntervalSince(points[other].at))
                    let distance = points[index].point.meters(to: points[other].point)
                    return gap > 0 && distance > 200 && distance / gap < 350
                }) { result.insert(index) }
            }
            start = end
        }
        return result
    }

    static func connectTransit(_ results: inout [FootprintAssessment], points: [TrackPoint]) {
        var first = 0
        while first < results.count {
            guard results[first].scene == .uncertain, results[first].role == .transit else { first += 1; continue }
            var end = first + 1
            while end < results.count, results[end].scene == .uncertain, results[end].role == .transit { end += 1 }
            if first > 0, end < results.count, results[first - 1].scene != .uncertain, results[end].scene != .uncertain,
               points[end].at.timeIntervalSince(points[first - 1].at) <= 12 * 3_600,
               (first...end).allSatisfy({ index in
                   let gap = points[index].at.timeIntervalSince(points[index - 1].at)
                   return gap > 0 && gap <= 30 * 60 && points[index].segmentID == points[index - 1].segmentID
                       && reliable(points[index]) && reliable(points[index - 1])
               }) {
                let scene: FootprintScene = results[first - 1].scene == .trip || results[end].scene == .trip ? .trip : .everyday
                for index in first..<end {
                    results[index].scene = scene
                    results[index].evidence = .connection
                }
            }
            first = end
        }
    }

    static func nights(_ run: Run, zone: TimeZone) -> Set<Date> {
        guard run.stopped, run.trustedAccuracy else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var day = calendar.startOfDay(for: run.start).addingTimeInterval(-86_400)
        var result: Set<Date> = []
        while day < run.end {
            guard let start = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: day),
                  let tomorrow = calendar.date(byAdding: .day, value: 1, to: day),
                  let end = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: tomorrow) else { break }
            if min(run.end, end).timeIntervalSince(max(run.start, start)) >= 2 * 3_600 { result.insert(calendar.startOfDay(for: start)) }
            day = tomorrow
        }
        return result
    }
}

struct FootprintClusterIndex {
    struct Cell: Hashable { var x: Int; var y: Int; var z: Int }
    var radius: Double
    var centers: [GeoPoint] = []
    private var cells: [Cell: [Int]] = [:]

    init(radius: Double) { self.radius = radius }

    mutating func cluster(_ point: GeoPoint) -> Int {
        let radians = Double.pi / 180, earth = 6_371_000.0
        let lat = point.latitude * radians, lon = point.longitude * radians
        let cell = Cell(x: Int(floor(earth * cos(lat) * cos(lon) / radius)),
                        y: Int(floor(earth * cos(lat) * sin(lon) / radius)), z: Int(floor(earth * sin(lat) / radius)))
        var candidates: [Int] = []
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 { candidates += cells[Cell(x: cell.x + x, y: cell.y + y, z: cell.z + z)] ?? [] }
            }
        }
        if let index = candidates.sorted().first(where: { centers[$0].meters(to: point) <= radius }) { return index }
        let index = centers.count
        centers.append(point)
        cells[cell, default: []].append(index)
        return index
    }
}
