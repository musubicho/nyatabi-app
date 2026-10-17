import Foundation

public struct TripAgenda: Hashable, Sendable {
    public struct Item: Hashable, Sendable {
        public var plan: Plan
        public var start: Date
        public var localDate: String
        public var localTime: String?
    }

    public var today: [Item]
    public var next: Item?

    public init(plans: [Plan], now: Date, timeZone: TimeZone) {
        let todayString = LocalClock.string(now, in: timeZone)
        let items = plans.compactMap { plan -> Item? in
            guard plan.canceledAt == nil, plan.deletedAt == nil, let date = plan.startDate else { return nil }
            let zone = plan.timeZone ?? timeZone.identifier
            let time = plan.startTime.flatMap { LocalClock.minutes($0) == nil ? nil : $0 }
            guard let start = LocalClock.instant(date, time ?? "00:00", zone) else { return nil }
            return Item(plan: plan, start: start, localDate: date, localTime: time)
        }
        today = items.filter { $0.localDate == todayString }
            .sorted { ($0.localTime == nil ? 1 : 0, $0.start) < ($1.localTime == nil ? 1 : 0, $1.start) }
        next = items.filter { $0.localTime == nil ? $0.localDate > todayString : $0.start > now }
            .min { $0.start < $1.start }
    }
}
