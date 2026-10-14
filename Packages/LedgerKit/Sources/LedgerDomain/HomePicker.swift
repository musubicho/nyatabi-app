import Foundation

public enum TripStage: Hashable, Sendable {
    case upcoming(daysLeft: Int)
    case inProgress(day: Int, count: Int)
    case finished

    public init?(ledger: Ledger, now: Date) {
        self.init(startsOn: ledger.startsOn, endsOn: ledger.endsOn, zone: HomePicker.zone(of: ledger), now: now)
    }

    public init?(startsOn: String?, endsOn: String?, zone: TimeZone, now: Date) {
        guard let start = startsOn, let end = endsOn else { return nil }
        let today = LocalClock.string(now, in: zone)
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

    public static let returnWindow = 14

    public static func featured(_ ledgers: [Ledger], open: Set<EntityID> = [], lastOpened: EntityID? = nil,
                                activity: [EntityID: Date] = [:], now: Date) -> Ledger? {
        let live = live(ledgers)
        let staged = live.compactMap { ledger in TripStage(ledger: ledger, now: now).map { (ledger, $0) } }
        let current = staged.filter { if case .inProgress = $0.1 { true } else { false } }
        if let latest = current.max(by: { ($0.0.startsOn ?? "") < ($1.0.startsOn ?? "") }) { return latest.0 }
        let soonest = staged.compactMap { entry -> (Ledger, Int)? in
            if case .upcoming(let days) = entry.1 { (entry.0, days) } else { nil }
        }.min { $0.1 < $1.1 }?.0
        if let soonest { return soonest }
        if let returned = live.filter({ isReturned($0, open: open, now: now) }).max(by: { ($0.endsOn ?? "") < ($1.endsOn ?? "") }) { return returned }
        let books = live.filter { !$0.isTrip }
        if let lastOpened, let opened = books.first(where: { $0.id == lastOpened }) { return opened }
        return books.max { recency($0, activity) < recency($1, activity) }
    }

    public static func isReturned(_ ledger: Ledger, open: Set<EntityID>, now: Date) -> Bool {
        guard open.contains(ledger.id), TripStage(ledger: ledger, now: now) == .finished, let end = ledger.endsOn,
              let since = LocalClock.days(from: end, to: LocalClock.string(now, in: zone(of: ledger))) else { return false }
        return since <= returnWindow
    }

    public static func choosable(_ ledgers: [Ledger], writable: Set<EntityID>, open: Set<EntityID>,
                                 activity: [EntityID: Date] = [:], now: Date) -> [Ledger] {
        let candidates = live(ledgers).filter { writable.contains($0.id) }
        let staged = candidates.map { ($0, TripStage(ledger: $0, now: now)) }
        let current = staged.filter { if case .inProgress = $0.1 { true } else { false } }.map(\.0)
            .sorted { ($0.startsOn ?? "") > ($1.startsOn ?? "") }
        let upcoming = staged.filter { if case .upcoming = $0.1 { true } else { false } }.map(\.0)
            .sorted { ($0.startsOn ?? "") < ($1.startsOn ?? "") }
        let returned = candidates.filter { isReturned($0, open: open, now: now) }.sorted { ($0.endsOn ?? "") > ($1.endsOn ?? "") }
        let books = candidates.filter { !$0.isTrip }.sorted { recency($0, activity) > recency($1, activity) }
        return current + upcoming + returned + books
    }

    public static func otherTrips(_ ledgers: [Ledger], featured: Ledger?, now: Date) -> [Ledger] {
        let trips = live(ledgers).filter { $0.id != featured?.id && TripStage(ledger: $0, now: now) != nil }
        let ahead = trips.filter { TripStage(ledger: $0, now: now) != .finished }.sorted { ($0.startsOn ?? "") < ($1.startsOn ?? "") }
        let past = trips.filter { TripStage(ledger: $0, now: now) == .finished }.sorted { ($0.endsOn ?? "") > ($1.endsOn ?? "") }
        return ahead + past
    }

    public static func target(_ choice: HomeTarget?, ledgers: [Ledger], writable: Set<EntityID>, open: Set<EntityID> = [],
                              lastOpened: EntityID? = nil, activity: [EntityID: Date] = [:], now: Date) -> Ledger? {
        let candidates = live(ledgers).filter { writable.contains($0.id) }
        switch choice {
        case .newTrip: return nil
        case .ledger(let id): if let picked = candidates.first(where: { $0.id == id }) { return picked }
        case nil: break
        }
        return featured(candidates, open: open, lastOpened: lastOpened, activity: activity, now: now)
    }

    private static func recency(_ ledger: Ledger, _ activity: [EntityID: Date]) -> (Date, Date) {
        (activity[ledger.id] ?? .distantPast, ledger.createdAt)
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
