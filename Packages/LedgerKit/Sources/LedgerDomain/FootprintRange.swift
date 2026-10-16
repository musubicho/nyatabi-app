import Foundation

public enum FootprintRange: Hashable, Sendable {
    case lastDay, today, week, month, year, all
    case trip(FootprintTrip)
    case custom(DateInterval)

    public static let presets: [FootprintRange] = [.lastDay, .today, .week, .month, .year, .all]
    private static let trackLimit: TimeInterval = 31 * 86_400 + 3_600

    public func interval(now: Date, calendar: Calendar) -> DateInterval? {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let days = { (count: Int) in DateInterval(start: calendar.date(byAdding: .day, value: 1 - count, to: today) ?? today, end: tomorrow) }
        switch self {
        case .lastDay: return DateInterval(start: now.addingTimeInterval(-86_400), end: now)
        case .today: return DateInterval(start: today, end: tomorrow)
        case .week: return days(7)
        case .month: return days(30)
        case .year: return calendar.dateInterval(of: .year, for: now)
        case .all: return nil
        case .trip(let trip): return trip.interval
        case .custom(let interval): return interval
        }
    }

    public func refreshed(with trips: [FootprintTrip]) -> FootprintRange {
        guard case .trip(let trip) = self, let fresh = trips.first(where: { $0.id == trip.id }) else { return self }
        return .trip(fresh)
    }

    public func showsTrack(now: Date, calendar: Calendar) -> Bool {
        guard let interval = interval(now: now, calendar: calendar) else { return false }
        return interval.duration <= Self.trackLimit
    }
}

public struct FootprintTripSpan: Hashable, Sendable {
    public var id: String
    public var name: String
    public var interval: DateInterval

    public init(id: String, name: String, interval: DateInterval) {
        self.id = id
        self.name = name
        self.interval = interval
    }
}

public struct FootprintTrip: Hashable, Sendable, Identifiable {
    public struct YearGroup: Hashable, Sendable {
        public var year: Int
        public var trips: [FootprintTrip]
    }

    public var id: String
    public var name: String
    public var interval: DateInterval

    public init(id: String, name: String, interval: DateInterval) {
        self.id = id
        self.name = name
        self.interval = interval
    }

    public static func == (lhs: FootprintTrip, rhs: FootprintTrip) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public static func collect(_ spans: [FootprintTripSpan], now: Date, hasPoints: (DateInterval) -> Bool) -> [FootprintTrip] {
        Dictionary(grouping: spans, by: \.id).values.compactMap { spans -> FootprintTrip? in
            guard let first = spans.first, let start = spans.map(\.interval.start).min(), start < now,
                  let end = spans.map(\.interval.end).max() else { return nil }
            let interval = DateInterval(start: start, end: min(end, now))
            return hasPoints(interval) ? FootprintTrip(id: first.id, name: first.name, interval: interval) : nil
        }
        .sorted { $0.interval.start > $1.interval.start }
    }

    public static func yearGroups(_ trips: [FootprintTrip], calendar: Calendar) -> (recent: [YearGroup], earlier: [YearGroup]) {
        let groups = Dictionary(grouping: trips) { calendar.component(.year, from: $0.interval.start) }
            .map { YearGroup(year: $0.key, trips: $0.value.sorted { $0.interval.start > $1.interval.start }) }
            .sorted { $0.year > $1.year }
        return (Array(groups.prefix(2)), Array(groups.dropFirst(2)))
    }
}

public enum FootprintRangeChip: Hashable, Sendable {
    case range(FootprintRange)
    case trips(Int)
    case custom

    public static let foldAfter = 3

    public static func chips(trips: [FootprintTrip]) -> [FootprintRangeChip] {
        let tripChips: [FootprintRangeChip] = trips.count <= foldAfter ? trips.map { .range(.trip($0)) } : [.trips(trips.count)]
        return FootprintRange.presets.map(FootprintRangeChip.range) + tripChips + [.custom]
    }
}

extension FootprintVisit {
    public func dates(in range: DateInterval?) -> [String] {
        guard let range else { return dates }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return dates.filter { date in
            guard let start = LocalClock.instant(date, "00:00", timeZone.identifier),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
            return start < range.end && end > range.start
        }
    }
}
