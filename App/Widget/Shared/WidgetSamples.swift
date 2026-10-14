import Foundation
import LedgerDomain

enum WidgetSamples {
    static func snapshot(now: Date = Date(), pro: Bool = true) -> WidgetSnapshot {
        let zone = TimeZone.current
        let today = LocalClock.string(now, in: zone)
        func day(_ offset: Int) -> String { LocalClock.adding(days: offset, to: today) ?? today }
        func plan(_ id: Int64, _ kind: PlanKind, _ title: String, hours: Double, route: String? = nil) -> WidgetPlan {
            let start = now.addingTimeInterval(hours * 3600)
            let time = start.formatted(Date.FormatStyle(timeZone: zone).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            return WidgetPlan(id: EntityID(rawValue: id), kind: kind, title: title, start: start,
                              localDate: LocalClock.string(start, in: zone), localTime: time, route: route)
        }
        let trip = WidgetLedger(id: EntityID(rawValue: 1), name: String(localized: "Kyoto"), isTrip: true, startsOn: day(-2), endsOn: day(4),
                                timeZone: zone.identifier, currency: "JPY", locked: false, day: today, todayTotal: 12_480, todayCount: 4,
                                month: String(today.prefix(7)), total: 86_300,
                                latest: .init(title: String(localized: "Lunch"), amount: Money(minor: 1_800, currency: "JPY")),
                                plans: [plan(10, .train, String(localized: "Shinkansen"), hours: 2, route: String(localized: "Kyoto → Tokyo")),
                                        plan(11, .lodging, String(localized: "Hotel check-in"), hours: 5)])
        let next = WidgetLedger(id: EntityID(rawValue: 2), name: String(localized: "Hokkaido"), isTrip: true, startsOn: day(5), endsOn: day(10),
                                timeZone: zone.identifier, currency: "CNY", locked: false, day: today, month: String(today.prefix(7)), total: 1_860_000,
                                plans: [plan(20, .flight, String(localized: "Flight to Sapporo"), hours: 5 * 24)])
        let back = WidgetLedger(id: EntityID(rawValue: 3), name: String(localized: "Osaka"), isTrip: true, startsOn: day(-9), endsOn: day(-5),
                                timeZone: zone.identifier, currency: "CNY", locked: false, day: today, month: String(today.prefix(7)), total: 986_000,
                                balance: .init(net: Money(minor: -32_000, currency: "CNY"), counterpart: String(localized: "Kobayashi"), others: 1))
        let daily = WidgetLedger(id: EntityID(rawValue: 4), name: String(localized: "Daily"), isTrip: false, timeZone: zone.identifier,
                                 currency: "CNY", locked: false, day: today, month: String(today.prefix(7)), monthTotal: 832_000,
                                 latest: .init(title: String(localized: "Lunch"), amount: Money(minor: 3_800, currency: "CNY")))
        return WidgetSnapshot(pro: .init(active: pro), autoOrder: [trip.id, next.id, back.id, daily.id], ledgers: [trip, next, back, daily])
    }

    static func trip(showsAmounts: Bool) -> WidgetFace {
        WidgetResolver.face(snapshot(), config: .init(content: .spend), autoPick: nil, date: Date(), showsAmounts: showsAmounts)
    }

    static func faces(now: Date = Date()) -> [(String, WidgetFace)] {
        let sample = snapshot(now: now)
        func face(_ ledger: Int64?, _ content: WidgetContent = .auto, shows: Bool = true, in snapshot: WidgetSnapshot? = nil) -> WidgetFace {
            WidgetResolver.face(snapshot ?? sample, config: .init(ledger: ledger.map(EntityID.init(rawValue:)), content: content),
                                autoPick: nil, date: now, showsAmounts: shows)
        }
        var protected = sample
        protected.ledgers[0].locked = true
        return [
            ("trip-spend", face(nil, .spend)),
            ("trip-journey", face(nil, .journey)),
            ("upcoming", face(2)),
            ("returned", face(3)),
            ("daily", face(4)),
            ("hidden", face(nil, .spend, shows: false)),
            ("protected", face(nil, in: protected)),
            ("empty", face(nil, in: WidgetSnapshot(pro: .init(active: true), autoOrder: [], ledgers: []))),
            ("locked", face(nil, in: snapshot(now: now, pro: false))),
        ]
    }
}
