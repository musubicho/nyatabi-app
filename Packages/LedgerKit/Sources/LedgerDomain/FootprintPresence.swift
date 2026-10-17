import Foundation

// Recurrence and excursions describe observed activity, never time spent in recording gaps.
struct FootprintPresence {
    typealias Day = FootprintActivityBuckets.Day
    typealias Region = FootprintActivityBuckets.Region

    struct Area {
        var center: GeoPoint
        var periods: [DateInterval]
    }

    let areas: [Area]
    let activity: Set<Int>

    init(buckets: FootprintActivityBuckets) {
        activity = buckets.activity
        var candidates: [Area] = []
        for region in buckets.regions {
            let days = region.days.filter(\.activity)
            var episodes: [[Day]] = []
            for day in days {
                if let last = episodes.last?.last, day.first.timeIntervalSince(last.last) <= 180 * 86_400 {
                    episodes[episodes.count - 1].append(day)
                } else { episodes.append([day]) }
            }
            let periods = episodes.compactMap { days -> DateInterval? in
                guard let first = days.first, let last = days.last,
                      last.first.timeIntervalSince(first.first) >= 28 * 86_400, Self.weeks(days).count >= 4 else { return nil }
                let returns = region.returns.filter { first.first <= $0 && $0 <= last.last }
                guard days.count >= 10 || returns.count >= 4 else { return nil }
                let start = floor(first.first.timeIntervalSince1970 / 86_400) * 86_400
                let end = (floor(last.last.timeIntervalSince1970 / 86_400) + 1) * 86_400
                return DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
            }
            if !periods.isEmpty { candidates.append(Area(center: region.center, periods: periods)) }
        }
        areas = candidates.compactMap { candidate in
            let periods = candidate.periods.filter { period in
                guard period.duration <= 45 * 86_400 else { return true }
                let returns = buckets.regions.first { $0.center == candidate.center }?.returns.filter { period.contains($0) } ?? []
                if returns.count >= 4 { return true }
                return !candidates.contains { other in
                    other.center.meters(to: candidate.center) > 50_000 && other.periods.contains {
                        $0.start < period.start && period.end < $0.end && $0.duration > 45 * 86_400
                    }
                }
            }
            return periods.isEmpty ? nil : Area(center: candidate.center, periods: periods)
        }
    }

    func anchors(at end: Date) -> [GeoPoint] {
        areas.filter { $0.periods.contains { $0.start < end && end <= $0.end.addingTimeInterval(45 * 86_400) } }.map(\.center)
    }

    func allowsHabit(at center: GeoPoint, date: Date) -> Bool {
        areas.contains { $0.center.meters(to: center) <= FootprintActivityBuckets.radius
            && $0.periods.contains { $0.start < date && date <= $0.end.addingTimeInterval(45 * 86_400) } }
    }

    static func weeks(_ days: [Day]) -> Set<Int> {
        // UTC is a stable fallback for presence dates; it is never used to infer overnight residence.
        Set(days.map { Int(floor(($0.first.timeIntervalSince1970 + 3 * 86_400) / (7 * 86_400))) })
    }

    func apply(to results: inout [FootprintAssessment], points: [TrackPoint], input: FootprintAnalysisInput, travelMeters: Double) throws {
        var cache: [Int: [GeoPoint]] = [:], far: Set<Int> = []
        for index in results.indices {
            if index.isMultiple(of: 4_096) { try Task.checkCancellation() }
            guard FootprintActivityDetector.reliable(points[index]) else { continue }
            let date = results[index].fix.at, day = Int(floor(date.timeIntervalSince1970 / 86_400))
            if cache[day] == nil { cache[day] = anchors(at: Date(timeIntervalSince1970: Double(day + 1) * 86_400)) }
            let manual = input.corrections.filter {
                ($0.role == .residence || $0.role == .routine) && $0.range.start <= date && date < $0.range.end
            }.compactMap(\.center) + input.homes.filter { $0.period.start <= date && date < $0.period.end }.map(\.center)
            let centers = (cache[day] ?? []) + manual
            guard let distance = centers.map({ $0.meters(to: results[index].fix.point) }).min() else { continue }
            if distance <= FootprintActivityBuckets.radius, ![.declared, .ledger].contains(results[index].evidence) {
                if results[index].scene != .everyday {
                    results[index].scene = .everyday
                    results[index].evidence = .presence
                }
            } else if distance >= FootprintActivityBuckets.radius + travelMeters { far.insert(index) }
        }
        Self.excursions(&results, far: far, activity: activity)
    }

    static func excursions(_ results: inout [FootprintAssessment], far: Set<Int>, activity: Set<Int>) {
        var departure: Int?, away: [Int] = [], previous: Date?
        for index in results.indices {
            let value = results[index]
            if let previous, value.fix.at.timeIntervalSince(previous) > 7 * 86_400 { departure = nil; away = [] }
            previous = value.fix.at
            if value.scene == .everyday {
                if let departure, let first = away.first, let last = away.last {
                    let start = results[departure], finish = results[index]
                    let span = results[last].fix.at.timeIntervalSince(results[first].fix.at)
                    let bins = Set(away.map { Int(floor(results[$0].fix.at.timeIntervalSince1970 / (30 * 60))) })
                    if away.contains(where: { activity.contains($0) }), finish.fix.at.timeIntervalSince(start.fix.at) <= 45 * 86_400,
                       span >= 2 * 3_600, bins.count >= 4, away.count >= 6 {
                        for item in away where results[item].scene == .uncertain {
                            results[item].scene = .trip
                            results[item].evidence = .excursion
                        }
                    }
                }
                departure = index
                away = []
            } else if departure != nil, far.contains(index) { away.append(index) }
        }
    }
}
