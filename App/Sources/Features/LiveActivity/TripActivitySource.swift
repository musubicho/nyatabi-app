import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

struct TripActivityInput: Hashable, Sendable {
    var ledgerId: EntityID
    var day: Int
    var dayCount: Int
    var stops: [TripStop]
    var tomorrow: [TripStop]
    var carry: [TripStop] = []
    var lodging: TripPoint?
    var spend: Money
    var count: Int
}

enum TripActivitySource {
    nonisolated static func build(_ db: Database, snapshot: WidgetSnapshot, now: Date) throws -> TripActivityInput? {
        for ledger in candidates(in: snapshot, now: now) {
            let plans = try Plan.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).fetchAll(db)
            let placeIds = plans.flatMap { [$0.placeId, $0.endPlaceId] }.compactMap(\.self).map(\.description)
            let places = try Place.filter(keys: placeIds).fetchAll(db)
            if let input = input(ledger: ledger, plans: plans, places: places, now: now) { return input }
        }
        return nil
    }

    static func candidates(in snapshot: WidgetSnapshot, now: Date) -> [WidgetLedger] {
        snapshot.autoOrder.compactMap(snapshot.ledger).filter { ledger in
            guard ledger.isTrip, !ledger.locked else { return false }
            if case .inProgress? = ledger.stage(at: now) { return true }
            return ledger.endsOn.flatMap { LocalClock.adding(days: 1, to: $0) } == LocalClock.string(now, in: ledger.zone)
        }
    }

    static func input(ledger: WidgetLedger, plans: [Plan], places: [Place], now: Date) -> TripActivityInput? {
        guard let startsOn = ledger.startsOn, let endsOn = ledger.endsOn else { return nil }
        let zone = ledger.timeZone
        let today = LocalClock.string(now, in: ledger.zone)
        guard let index = LocalClock.days(from: startsOn, to: today), let span = LocalClock.days(from: startsOn, to: endsOn) else { return nil }
        let day = index + 1
        let count = span + 1
        func within(_ day: Int) -> Bool { day >= 1 && day <= count }
        func stopsOn(_ date: String?, at time: String) -> [TripStop] {
            date.flatMap { LocalClock.instant($0, time, zone) }.map { Self.stops(plans, places: places, now: $0, zone: zone) } ?? []
        }
        let todayStops = within(day) ? Self.stops(plans, places: places, now: now, zone: zone) : []
        let yesterday = within(day - 1) ? stopsOn(LocalClock.adding(days: -1, to: today), at: "12:00") : []
        let carry = (TripActivityPlanner.day(yesterday)?.end ?? .distantPast) > now ? yesterday : []
        guard !todayStops.isEmpty || !carry.isEmpty else { return nil }
        let spend = ledger.today(at: now)
        return TripActivityInput(ledgerId: ledger.id, day: day, dayCount: count, stops: todayStops,
                                 tomorrow: within(day + 1) ? stopsOn(LocalClock.adding(days: 1, to: today), at: "00:00") : [],
                                 carry: carry, lodging: lodging(plans, places: places, today: today), spend: spend.total, count: spend.count)
    }

    static func stops(_ plans: [Plan], places: [Place], now: Date, zone: String) -> [TripStop] {
        let points = Dictionary(places.map { ($0.id, TripPoint(latitude: $0.latitude, longitude: $0.longitude)) }) { first, _ in first }
        let live = plans.filter { $0.canceledAt == nil && $0.deletedAt == nil }
        return TripAgenda(plans: live, now: now, timeZone: TimeZone(identifier: zone) ?? .current).today.compactMap { item in
            guard item.localTime != nil else { return nil }
            let plan = item.plan
            let end = plan.endTime.flatMap { time in
                LocalClock.instant(plan.endDate ?? item.localDate, time, plan.endTimeZone ?? plan.timeZone ?? zone)
            }
            let origin = plan.placeId.flatMap { points[$0] }
            let destination = plan.kind.isTransport ? plan.endPlaceId.flatMap { points[$0] } : origin
            return TripStop(id: plan.id, kind: plan.kind, title: plan.title, start: item.start, end: end,
                            origin: plan.kind.isTransport ? origin : nil, destination: destination)
        }
    }

    static func lodging(_ plans: [Plan], places: [Place], today: String) -> TripPoint? {
        let stay = plans.first { plan in
            guard plan.kind == .lodging, plan.canceledAt == nil, plan.deletedAt == nil, plan.placeId != nil,
                  let start = plan.startDate, start <= today else { return false }
            return plan.endDate.map { today < $0 } ?? (start == today)
        }
        guard let id = stay?.placeId, let place = places.first(where: { $0.id == id }) else { return nil }
        return TripPoint(latitude: place.latitude, longitude: place.longitude)
    }

    static func spend(_ money: Money, count: Int, showsSpend: Bool, showsAmounts: Bool) -> TripActivityAttributes.Spend {
        guard showsSpend else { return .hidden }
        return showsAmounts ? .shown(money, count: count) : .masked(currency: money.currency, count: count)
    }

    static func state(_ moment: TripActivityMoment, day: Int, dayCount: Int, spend: TripActivityAttributes.Spend, outingMeters: Double? = nil) -> TripActivityAttributes.ContentState {
        func stop(_ stop: TripStop?) -> TripActivityAttributes.Stop? {
            stop.map { TripActivityAttributes.Stop(id: $0.id, kind: $0.kind, title: $0.title, start: $0.start, end: $0.end) }
        }
        return TripActivityAttributes.ContentState(phase: moment.phase, plan: stop(moment.plan), later: stop(moment.later), progress: moment.progress,
                                                   spend: spend, day: day, dayCount: dayCount, outingMeters: outingMeters)
    }
}
