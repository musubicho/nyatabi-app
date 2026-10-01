import Foundation

public enum TripStage: Hashable, Sendable {
    case upcoming(daysLeft: Int)
    case inProgress(day: Int, count: Int)
    case finished

    public init?(ledger: Ledger, now: Date) {
        guard let start = ledger.startsOn, let end = ledger.endsOn else { return nil }
        let today = LocalClock.string(now, in: HomePicker.zone(of: ledger))
        guard let toStart = LocalClock.days(from: today, to: start), let span = LocalClock.days(from: start, to: end), span >= 0 else { return nil }
        if toStart > 0 { self = .upcoming(daysLeft: toStart) }
        else if -toStart > span { self = .finished }
        else { self = .inProgress(day: 1 - toStart, count: span + 1) }
    }
}

public enum HomeTarget: Hashable, Sendable {
    case ledger(EntityID)
    case newTrip
}

public enum HomePicker {
    public static func zone(of ledger: Ledger) -> TimeZone {
        ledger.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    public static func featured(_ ledgers: [Ledger], now: Date) -> Ledger? {
        let staged = live(ledgers).compactMap { ledger in TripStage(ledger: ledger, now: now).map { (ledger, $0) } }
        let current = staged.filter { if case .inProgress = $0.1 { true } else { false } }
        if let latest = current.max(by: { ($0.0.startsOn ?? "") < ($1.0.startsOn ?? "") }) { return latest.0 }
        return staged.compactMap { entry -> (Ledger, Int)? in
            if case .upcoming(let days) = entry.1 { (entry.0, days) } else { nil }
        }.min { $0.1 < $1.1 }?.0
    }

    public static func otherTrips(_ ledgers: [Ledger], featured: Ledger?, now: Date) -> [Ledger] {
        let trips = live(ledgers).filter { $0.id != featured?.id && TripStage(ledger: $0, now: now) != nil }
        let ahead = trips.filter { TripStage(ledger: $0, now: now) != .finished }.sorted { ($0.startsOn ?? "") < ($1.startsOn ?? "") }
        let past = trips.filter { TripStage(ledger: $0, now: now) == .finished }.sorted { ($0.endsOn ?? "") > ($1.endsOn ?? "") }
        return ahead + past
    }

    public static func target(_ choice: HomeTarget?, ledgers: [Ledger], writable: Set<EntityID>, now: Date) -> Ledger? {
        let candidates = live(ledgers).filter { writable.contains($0.id) }
        switch choice {
        case .newTrip: return nil
        case .ledger(let id): if let picked = candidates.first(where: { $0.id == id }) { return picked }
        case nil: break
        }
        return featured(candidates, now: now)
    }

    private static func live(_ ledgers: [Ledger]) -> [Ledger] {
        ledgers.filter { $0.deletedAt == nil && $0.archivedAt == nil }
    }
}

public struct TripProgress: Hashable, Sendable {
    public var ideas: Int
    public var unbooked: Int
    public var scheduledDays: Int
    public var totalDays: Int

    public init(ideas: Int, unbooked: Int, scheduledDays: Int, totalDays: Int) {
        self.ideas = ideas
        self.unbooked = unbooked
        self.scheduledDays = scheduledDays
        self.totalDays = totalDays
    }

    public init(plans: [Plan], startsOn: String, endsOn: String) {
        let live = plans.filter { $0.canceledAt == nil && $0.deletedAt == nil }
        ideas = live.count { $0.startDate == nil }
        unbooked = live.count { plan in
            if plan.kind.isTransport { return plan.confirmation == nil }
            return plan.kind == .lodging && plan.placeId == nil && plan.confirmation == nil
        }
        scheduledDays = Set(live.compactMap { plan -> String? in
            guard plan.kind != .lodging, plan.startTime != nil, let date = plan.startDate, date >= startsOn, date <= endsOn else { return nil }
            return date
        }).count
        totalDays = (LocalClock.days(from: startsOn, to: endsOn) ?? 0) + 1
    }

    public static func nextPlan(_ plans: [Plan], now: Date, timeZone: TimeZone) -> Plan? {
        let today = LocalClock.string(now, in: timeZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0)
        return plans
            .filter { $0.canceledAt == nil && $0.deletedAt == nil && $0.startDate == today }
            .compactMap { plan in plan.startTime.flatMap(LocalClock.minutes).map { (plan, $0) } }
            .filter { $0.1 > minute }
            .min { $0.1 < $1.1 }?.0
    }
}
