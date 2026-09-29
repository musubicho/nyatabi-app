import Foundation

public struct TripDay: Hashable, Sendable {
    public var index: Int
    public var count: Int

    public init(index: Int, count: Int) {
        self.index = index
        self.count = count
    }

    public init?(startsOn: String?, endsOn: String?, on date: Date, calendar: Calendar = .current) {
        guard let start = startsOn.flatMap({ Self.day($0, calendar) }), let end = endsOn.flatMap({ Self.day($0, calendar) }),
              let count = calendar.dateComponents([.day], from: start, to: end).day,
              let index = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day,
              (0...count).contains(index) else { return nil }
        self.init(index: index + 1, count: count + 1)
    }

    private static func day(_ value: String, _ calendar: Calendar) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
