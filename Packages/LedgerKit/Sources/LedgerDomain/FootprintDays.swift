import Foundation

public struct FootprintDay: Hashable, Sendable {
    public var date: String
    public var kind: FootprintScene
    public var center: GeoPoint
    public var undeterminedStays: Int
    public var undeterminedSeconds: TimeInterval
}

public struct FootprintDayChange: Hashable, Sendable {
    public var dates: [String]
    public var from: FootprintScene
    public var to: FootprintScene
    public var center: GeoPoint
}

public enum FootprintDays {
    public static func changes(from before: [FootprintDay], to after: [FootprintDay]) -> [FootprintDayChange] {
        let previous = Dictionary(before.map { ($0.date, $0.kind) }, uniquingKeysWith: { first, _ in first })
        var result: [FootprintDayChange] = []
        for day in after.sorted(by: { $0.date < $1.date }) {
            guard let from = previous[day.date], from != day.kind else { continue }
            if let last = result.last, last.from == from, last.to == day.kind, let previousDate = last.dates.last, follows(previousDate, day.date) {
                result[result.count - 1].dates.append(day.date)
            } else {
                result.append(FootprintDayChange(dates: [day.date], from: from, to: day.kind, center: day.center))
            }
        }
        return result
    }

    static func follows(_ earlier: String, _ later: String) -> Bool {
        guard let start = LocalClock.instant(earlier, "12:00", "GMT"), let end = LocalClock.instant(later, "12:00", "GMT") else { return false }
        return end.timeIntervalSince(start) == 86_400
    }

    public static func make(_ assessments: [FootprintAssessment], timeZone: TimeZone) -> [FootprintDay] {
        Dictionary(grouping: assessments, by: { LocalClock.string($0.fix.at, in: timeZone) }).map { date, values in
            let scenes = Dictionary(grouping: values, by: \.scene).mapValues { $0.reduce(0) { $0 + $1.staySeconds } }
            let kind: FootprintScene = (scenes[.trip] ?? 0) > 0 ? .trip : (scenes[.everyday] ?? 0) > 0 ? .everyday : .uncertain
            let places = Dictionary(grouping: values, by: { FootprintAnalysisInput.geocodeKey($0.center) })
            let center = places.values.max { $0.reduce(0) { $0 + $1.staySeconds } < $1.reduce(0) { $0 + $1.staySeconds } }?.first?.center
            let open = values.filter { $0.scene == .uncertain && [.temporary, .visit].contains($0.role) && $0.staySeconds > 0 }
            return FootprintDay(date: date, kind: kind, center: center ?? values[0].center,
                                undeterminedStays: Set(open.map { FootprintAnalysisInput.geocodeKey($0.center) }).count,
                                undeterminedSeconds: open.reduce(0) { $0 + $1.staySeconds })
        }.sorted { $0.date > $1.date }
    }
}
