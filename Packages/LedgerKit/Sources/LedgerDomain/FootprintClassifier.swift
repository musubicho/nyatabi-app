import Foundation

public enum FootprintClassifier {
    public static let version = 4
    // Presence merges activity up to 180 days apart, so a window needs that much history on each side to match a full run.
    public static let contextMargin: TimeInterval = 180 * 86_400
    public enum Failure: Error { case invalidParameters, invalidCoordinates }

    public struct Parameters: Sendable {
        public var radius: Double
        public var windowDays: Double
        public var travelMeters: Double

        public init(radius: Double = 200, windowDays: Double = 60, travelMeters: Double = 50_000) {
            self.radius = radius
            self.windowDays = windowDays
            self.travelMeters = travelMeters
        }
    }

    struct Habit {
        var center: GeoPoint
        var role: FootprintRole
        var first: Date
        var last: Date
    }

    public static func analyze(_ input: FootprintAnalysisInput, parameters: Parameters = Parameters(),
                               progress: @Sendable (Double) -> Void = { _ in }) throws -> [FootprintAssessment] {
        guard parameters.radius.isFinite, parameters.radius > 0, parameters.windowDays.isFinite, parameters.windowDays > 0,
              parameters.travelMeters.isFinite, parameters.travelMeters > 0 else { throw Failure.invalidParameters }
        guard input.points.allSatisfy({ $0.at.timeIntervalSince1970.isFinite && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude) })
        else { throw Failure.invalidCoordinates }
        let points = input.points.sorted {
            if $0.at != $1.at { return $0.at < $1.at }
            if $0.latitude != $1.latitude { return $0.latitude < $1.latitude }
            return $0.longitude < $1.longitude
        }
        var runs = try FootprintActivityDetector.runs(points, radius: parameters.radius, stays: input.stays)
        var moving = FootprintActivityDetector.moving(points)
        moving.formUnion(points.indices.filter { moves($0, points: points) })
        let buckets = try FootprintActivityBuckets(points: points, runs: runs, moving: moving, input: input)
        let presence = FootprintPresence(buckets: buckets)
        var clusters = FootprintClusterIndex(radius: parameters.radius)
        for index in runs.indices {
            runs[index].cluster = clusters.cluster(runs[index].center)
            runs[index].center = clusters.centers[runs[index].cluster]
        }
        let eligible = runs.filter { run in
            run.stopped && !run.indices.contains { index in
                input.contexts[FootprintFix(points[index])] == .trip || input.trips.contains { $0.start <= points[index].at && points[index].at < $0.end }
                    || input.corrections.contains { $0.scene == .trip && $0.contains(FootprintFix(points[index])) }
            }
        }
        let groups = Dictionary(grouping: eligible, by: \.cluster)
        let awaySupport = awayDurations(runs)
        var result: [FootprintAssessment] = []
        var cache: [Int: [Int: Habit]] = [:]
        for (index, run) in runs.enumerated() {
            try Task.checkCancellation()
            let day = Int(floor(run.start.timeIntervalSince1970 / 86_400))
            let habits: [Int: Habit]
            if let cached = cache[day] { habits = cached } else {
                let end = Date(timeIntervalSince1970: Double(day + 1) * 86_400)
                habits = try habitsAt(end, groups: groups, input: input, parameters: parameters).mapValues { habit in
                    guard presence.allowsHabit(at: habit.center, date: end) else {
                        var uncertain = habit
                        uncertain.role = .uncertain
                        return uncertain
                    }
                    return habit
                }
                cache[day] = habits
            }
            let assessment = classify(run, fix: FootprintFix(points[run.indices.lowerBound]), habits: habits, input: input,
                                      parameters: parameters, awaySeconds: awaySupport[index] ?? 0)
            result += assess(run, template: assessment, points: points, input: input, moving: moving)
            if index.isMultiple(of: 100) { progress(Double(index) / Double(max(1, runs.count))) }
        }
        try presence.apply(to: &result, points: points, input: input, travelMeters: parameters.travelMeters)
        FootprintActivityDetector.connectTransit(&result, points: points)
        for index in result.indices where input.homes.contains(where: { $0.contains(result[index].fix) }) {
            result[index].scene = .everyday
            result[index].role = .residence
            result[index].evidence = .home
        }
        progress(1)
        return result
    }

    // Points just before new ones may belong to the same run, whose stay time only becomes known once the run grows.
    public static func passRange(for unclassified: DateInterval) -> DateInterval {
        DateInterval(start: unclassified.start.addingTimeInterval(-86_400), end: unclassified.end)
    }

    public static func changedRange(from old: [DateInterval], to new: [DateInterval]) -> DateInterval? {
        let changed = Set(old).symmetricDifference(Set(new))
        guard let start = changed.map(\.start).min(), let end = changed.map(\.end).max() else { return nil }
        return DateInterval(start: start, end: end)
    }

    public static func analyze(_ input: FootprintAnalysisInput, within range: DateInterval, parameters: Parameters = Parameters(),
                               progress: @Sendable (Double) -> Void = { _ in }) throws -> [FootprintAssessment] {
        let context = DateInterval(start: range.start.addingTimeInterval(-contextMargin), end: range.end.addingTimeInterval(contextMargin))
        var windowed = input
        windowed.points = input.points.filter { context.start <= $0.at && $0.at < context.end }
        windowed.stays = input.stays.filter { $0.departedAt >= context.start && $0.arrivedAt < context.end }
        return try analyze(windowed, parameters: parameters, progress: progress).filter { range.start <= $0.fix.at && $0.fix.at < range.end }
    }

    static func habitsAt(_ end: Date, groups: [Int: [FootprintActivityDetector.Run]], input: FootprintAnalysisInput,
                         parameters: Parameters) throws -> [Int: Habit] {
        var result: [Int: Habit] = [:]
        for (cluster, runs) in groups {
            try Task.checkCancellation()
            for offset in [0.0, parameters.windowDays / 2, parameters.windowDays] {
                let windowEnd = end.addingTimeInterval(offset * 86_400), windowStart = windowEnd.addingTimeInterval(-parameters.windowDays * 86_400)
                let recent = runs.filter { windowStart <= $0.start && $0.end < windowEnd }
                guard let first = recent.first, first.start < end, let habit = habit(recent, input: input) else { continue }
                result[cluster] = habit
                break
            }
        }
        let candidates = result
        for (cluster, candidate) in candidates where candidates.values.contains(where: {
            $0.last < candidate.first && $0.center.meters(to: candidate.center) > 50_000
        }) { result[cluster]?.role = .uncertain }
        return result
    }

    static func habit(_ runs: [FootprintActivityDetector.Run], input: FootprintAnalysisInput) -> Habit? {
        guard let first = runs.first, let last = runs.last, last.start.timeIntervalSince(first.start) >= 28 * 86_400 else { return nil }
        let zone = input.timeZones[FootprintAnalysisInput.geocodeKey(first.center)].flatMap(TimeZone.init(identifier:))
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = zone ?? .gmt
        let days = Set(runs.map { calendar.startOfDay(for: $0.start) })
        let weeks = Set(days.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start })
        guard days.count >= 10, weeks.count >= 4 else { return nil }
        let nights = zone.map { zone in Set(runs.flatMap { FootprintActivityDetector.nights($0, zone: zone) }) } ?? []
        let nightWeeks = Set(nights.compactMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start })
        return Habit(center: first.center, role: nights.count >= 8 && nightWeeks.count >= 3 ? .residence : .routine, first: first.start, last: last.end)
    }

    static func classify(_ run: FootprintActivityDetector.Run, fix: FootprintFix, habits: [Int: Habit], input: FootprintAnalysisInput,
                         parameters: Parameters, awaySeconds: TimeInterval) -> FootprintAssessment {
        let zone = input.timeZones[FootprintAnalysisInput.geocodeKey(run.center)].flatMap(TimeZone.init(identifier:))
        let overnight = zone.map { !FootprintActivityDetector.nights(run, zone: $0).isEmpty } ?? false
        let extended = run.stopped && (run.end.timeIntervalSince(run.start) >= 6 * 3_600 || overnight)
        let role: FootprintRole = run.stopped ? (extended ? .temporary : .visit) : .uncertain
        var result = FootprintAssessment(fix: fix, center: run.center, scene: .uncertain, role: role,
                                        evidence: run.stopped ? (extended ? .extended : .stopped) : .insufficient)
        if let habit = habits[run.cluster], run.stopped {
            if habit.role == .uncertain { result.evidence = .insufficient }
            else {
                result.scene = .everyday
                result.role = habit.role
                result.evidence = habit.role == .residence ? .overnight : .repeated
            }
        } else {
            let manual = input.corrections.filter {
                ($0.role == .residence || $0.role == .routine) && $0.range.start <= run.start && run.start < $0.range.end
            }.compactMap(\.center) + input.homes.filter { $0.period.start <= run.start && run.start < $0.period.end }.map(\.center)
            let centers = habits.values.filter { $0.role != .uncertain }.map(\.center) + manual
            if let distance = centers.map({ $0.meters(to: run.center) }).min() {
                if distance <= 5_000 {
                    result.scene = .everyday
                    result.evidence = .nearby
                } else if distance >= 5_000 + parameters.travelMeters && (extended || awaySeconds >= 6 * 3_600) {
                    result.scene = .trip
                    result.evidence = .away
                }
            }
        }
        return result
    }

    static func awayDurations(_ runs: [FootprintActivityDetector.Run]) -> [Int: TimeInterval] {
        var regions = FootprintClusterIndex(radius: 25_000)
        var keys: [Int: String] = [:], duration: [String: TimeInterval] = [:]
        for (index, run) in runs.enumerated() {
            let region = regions.cluster(run.center)
            let key = "\(region)|\(Int(floor(run.start.timeIntervalSince1970 / 86_400)))"
            keys[index] = key
            if run.stopped { duration[key, default: 0] += run.end.timeIntervalSince(run.start) }
        }
        return keys.mapValues { duration[$0] ?? 0 }
    }

    static func assess(_ run: FootprintActivityDetector.Run, template: FootprintAssessment, points: [TrackPoint],
                       input: FootprintAnalysisInput, moving: Set<Int>) -> [FootprintAssessment] {
        run.indices.map { index in
            let point = points[index]
            var value = template
            value.fix = FootprintFix(point)
            value.staySeconds = run.stopped && index + 1 < run.indices.upperBound ? points[index + 1].at.timeIntervalSince(point.at) : 0
            if !FootprintActivityDetector.reliable(point) {
                value.scene = .uncertain
                value.role = .uncertain
                value.evidence = .insufficient
            }
            if !run.stopped, FootprintActivityDetector.reliable(point), moving.contains(index) {
                value.role = .transit
                value.evidence = .moving
            }
            if input.contexts[value.fix] == .trip {
                value.scene = .trip
                value.evidence = .declared
            } else if input.trips.contains(where: { $0.start <= point.at && point.at < $0.end }) {
                value.scene = .trip
                value.evidence = .ledger
            }
            return value
        }
    }

    static func moves(_ index: Int, points: [TrackPoint]) -> Bool {
        [index - 1, index + 1].contains { other in
            guard points.indices.contains(other) else { return false }
            let left = points[index], right = points[other]
            let gap = abs(left.at.timeIntervalSince(right.at)), distance = left.point.meters(to: right.point)
            return gap > 0 && gap <= 30 * 60 && distance > 200 && distance / gap < 350
                && left.segmentID == right.segmentID && FootprintActivityDetector.reliable(right)
        }
    }
}
