import Foundation
import LedgerDomain

enum WidgetContent: String, CaseIterable, Sendable {
    case auto, spend, journey
}

struct WidgetFace: Hashable, Sendable {
    enum State: Hashable, Sendable { case locked, empty, protected, ledger }
    enum Header: Hashable, Sendable { case none, day(Int, of: Int), ended, month(String) }
    enum SpendLabel: Hashable, Sendable { case today(count: Int), recorded, month, trip }

    enum Primary: Hashable, Sendable {
        case spend(SpendLabel, Money)
        case balance(Money)
        case plan(WidgetPlan)
        case countdown(days: Int)
    }

    enum Secondary: Hashable, Sendable {
        case plan(WidgetPlan)
        case spend(SpendLabel, Money)
        case countdown(days: Int)
        case counterpart(String?, others: Int)
        case latest(String, Money)
        case settled
    }

    struct Switcher: Hashable, Sendable {
        var index: Int
        var count: Int
    }

    var state: State
    var ledgerId: EntityID?
    var name = ""
    var today = ""
    var isTrip = false
    var header = Header.none
    var switcher: Switcher?
    var primary: Primary?
    var secondary: Secondary?
    var showsAmounts = true
    var approximate = false
    var link = WidgetLink(.home)

    static let locked = WidgetFace(state: .locked, link: WidgetLink(.pro))
    static let empty = WidgetFace(state: .empty, link: WidgetLink(.home))
}

enum WidgetResolver {
    struct Config: Hashable, Sendable {
        var ledger: EntityID?
        var content = WidgetContent.auto
    }

    static func face(_ snapshot: WidgetSnapshot, config: Config, autoPick: EntityID?, date: Date,
                     showsAmounts: Bool, requiresPro: Bool = true) -> WidgetFace {
        if requiresPro, !snapshot.pro.isActive(at: date) { return .locked }
        guard let (ledger, switcher) = resolve(snapshot, pinned: config.ledger, autoPick: autoPick, date: date) else { return .empty }
        var face = WidgetFace(state: .ledger, ledgerId: ledger.id, name: ledger.name, isTrip: ledger.isTrip, switcher: switcher,
                              showsAmounts: showsAmounts, approximate: ledger.approximate, link: WidgetLink(.open, ledgerId: ledger.id))
        face.today = LocalClock.string(date, in: ledger.zone)
        guard !ledger.locked else {
            face.state = .protected
            return face
        }
        let stage = ledger.isTrip ? ledger.stage(at: date) : nil
        let content = content(for: ledger, requested: config.content, date: date)
        switch stage {
        case .inProgress(let day, let count):
            face.header = .day(day, of: count)
            let today = ledger.today(at: date)
            let next = nextPlan(ledger, after: date)
            if content == .journey, let next {
                face.primary = .plan(next)
                face.secondary = .spend(.today(count: today.count), today.total)
                face.link = WidgetLink(.plan, ledgerId: ledger.id, planId: next.id)
            } else {
                face.primary = .spend(.today(count: today.count), today.total)
                if let next, sameDay(next.start, date, ledger.zone) { face.secondary = .plan(next) }
                else if let latest = today.latest { face.secondary = .latest(latest.title, latest.amount) }
            }
        case .upcoming(let days):
            if content == .journey {
                face.primary = .countdown(days: days)
                face.secondary = nextPlan(ledger, after: date).map { .plan($0) } ?? .spend(.recorded, ledger.money(ledger.total))
            } else {
                face.primary = .spend(.recorded, ledger.money(ledger.total))
                face.secondary = .countdown(days: days)
            }
        case .finished:
            face.header = .ended
            if let balance = ledger.balance, balance.net.minor != 0 {
                face.primary = .balance(balance.net)
                face.secondary = .counterpart(balance.counterpart, others: balance.others)
                face.link = WidgetLink(.settle, ledgerId: ledger.id)
            } else {
                face.primary = .spend(.trip, ledger.money(ledger.total))
                face.secondary = .settled
            }
        case nil:
            face.header = .month(String(LocalClock.string(date, in: ledger.zone).prefix(7)))
            face.primary = .spend(.month, ledger.monthTotal(at: date))
            if let latest = ledger.today(at: date).latest { face.secondary = .latest(latest.title, latest.amount) }
        }
        return face
    }

    static func resolve(_ snapshot: WidgetSnapshot, pinned: EntityID?, autoPick: EntityID?,
                        date: Date) -> (WidgetLedger, WidgetFace.Switcher?)? {
        if let pinned, let ledger = snapshot.ledger(pinned) { return (ledger, nil) }
        let candidates = candidates(snapshot, date: date)
        let chosen = autoPick.flatMap { pick in candidates.contains(pick) ? pick : nil }
            ?? snapshot.autoOrder.first { snapshot.ledger($0) != nil }
        guard let chosen, let ledger = snapshot.ledger(chosen) else { return nil }
        guard candidates.count > 1, let index = candidates.firstIndex(of: chosen) else { return (ledger, nil) }
        return (ledger, WidgetFace.Switcher(index: index + 1, count: candidates.count))
    }

    static func candidates(_ snapshot: WidgetSnapshot, date: Date) -> [EntityID] {
        snapshot.autoOrder.compactMap(snapshot.ledger).filter { ledger in
            guard ledger.isTrip else { return false }
            switch ledger.stage(at: date) {
            case .inProgress, .upcoming: return true
            case .finished, nil: return false
            }
        }.map(\.id)
    }

    static func nextPick(_ snapshot: WidgetSnapshot, current: EntityID?, date: Date) -> EntityID? {
        let candidates = candidates(snapshot, date: date)
        guard !candidates.isEmpty else { return nil }
        guard let current, let index = candidates.firstIndex(of: current) else { return candidates.count > 1 ? candidates[1] : candidates[0] }
        return candidates[(index + 1) % candidates.count]
    }

    static func content(for ledger: WidgetLedger, requested: WidgetContent, date: Date) -> WidgetContent {
        guard ledger.isTrip else { return .spend }
        switch ledger.stage(at: date) {
        case .inProgress:
            guard let next = nextPlan(ledger, after: date) else { return .spend }
            if requested == .auto { return sameDay(next.start, date, ledger.zone) ? .journey : .spend }
            return requested
        case .upcoming:
            return requested == .spend ? .spend : .journey
        case .finished, nil:
            return .spend
        }
    }

    static func nextPlan(_ ledger: WidgetLedger, after date: Date) -> WidgetPlan? {
        ledger.plans.filter { $0.start > date }.min { $0.start < $1.start }
    }

    static func entryDates(_ snapshot: WidgetSnapshot, ledger id: EntityID?, from date: Date) -> [Date] {
        let ledger = id.flatMap(snapshot.ledger)
        let horizon = date.addingTimeInterval(48 * 3600)
        var dates: Set<Date> = [date]
        for plan in ledger?.plans ?? [] where plan.start > date && plan.start < horizon { dates.insert(plan.start) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ledger?.zone ?? .current
        if let midnight = calendar.nextDate(after: date, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) {
            dates.insert(midnight)
        }
        if let expiry = snapshot.pro.expiresAt, expiry > date, expiry < horizon { dates.insert(expiry) }
        return Array(dates.sorted().prefix(24))
    }

    private static func sameDay(_ lhs: Date, _ rhs: Date, _ zone: TimeZone) -> Bool {
        LocalClock.string(lhs, in: zone) == LocalClock.string(rhs, in: zone)
    }
}
