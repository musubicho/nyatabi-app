import Foundation

public struct TripDay: Hashable, Sendable {
    public var index: Int
    public var count: Int

    public init(index: Int, count: Int) {
        self.index = index
        self.count = count
    }

    public init?(startsOn: String?, endsOn: String?, on date: Date, calendar: Calendar = .current) {
        guard let progress = Self.progress(startsOn: startsOn, endsOn: endsOn, on: date, calendar: calendar),
              (1...progress.count).contains(progress.index) else { return nil }
        self = progress
    }

    public static func progress(startsOn: String?, endsOn: String?, on date: Date, calendar: Calendar = .current) -> TripDay? {
        guard let start = startsOn.flatMap({ day($0, calendar) }), let end = endsOn.flatMap({ day($0, calendar) }),
              let span = calendar.dateComponents([.day], from: start, to: end).day, span >= 0,
              let offset = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day else { return nil }
        return TripDay(index: min(max(offset + 1, 0), span + 2), count: span + 1)
    }

    private static func day(_ value: String, _ calendar: Calendar) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
