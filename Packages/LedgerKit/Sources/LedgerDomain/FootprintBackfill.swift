import Foundation

// "Fill in what I didn't record today": which stays to ask about, and which already have a spend.
public enum FootprintBackfill {
    // A spend this close to a stay belongs to it, as on the day recap.
    public static let margin: TimeInterval = 10 * 60
    public static let limit = 10
    // A same-day spend placed this close to a stay belongs to it, whatever time it was logged at.
    public static let radius: Double = 150

    // A recorded spend: when, and where when it has a place or a location.
    public struct Spend: Hashable, Sendable {
        public var at: Date
        public var point: GeoPoint?
        public init(at: Date, point: GeoPoint? = nil) {
            self.at = at
            self.point = point
        }
    }

    public struct Recorded: Hashable, Sendable {
        public var stay: FootprintSegment
        public var expenseIndex: Int
    }

    // Stays come newest first. Home, transit and overnight stays are never asked about.
    public static func split(_ stays: [FootprintSegment], spends: [Spend], timeZone: TimeZone, limit: Int = limit)
        -> (open: [FootprintSegment], recorded: [Recorded]) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var open: [FootprintSegment] = [], recorded: [Recorded] = []
        for stay in stays where stay.kind == .stay && stay.role != .residence && stay.role != .transit
            && calendar.isDate(stay.range.start, inSameDayAs: stay.range.end) {
            let window = DateInterval(start: stay.range.start.addingTimeInterval(-margin), end: stay.range.end.addingTimeInterval(margin))
            let index = spends.firstIndex { window.contains($0.at) } ?? spends.firstIndex { spend in
                guard let point = spend.point, calendar.isDate(spend.at, inSameDayAs: stay.range.start) else { return false }
                return point.meters(to: stay.center) <= radius
            }
            if let index {
                recorded.append(Recorded(stay: stay, expenseIndex: index))
            } else if open.count < limit {
                open.append(stay)
            }
        }
        return (open, recorded)
    }
}
