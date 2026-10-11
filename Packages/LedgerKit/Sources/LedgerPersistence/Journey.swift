import Foundation
import LedgerDomain

public struct Journey: Hashable, Sendable {
    public enum Item: Hashable, Sendable {
        case plan(EntityID, linked: [EntityID])
        case expense(EntityID)
        case checkout(EntityID)
        case arrival(EntityID)
        case night(EntityID, index: Int, count: Int)
    }

    public struct Day: Hashable, Sendable {
        public var date: String
        public var tripDay: Int?
        public var items: [Item]
        public var totals: [Money]
    }

    public enum Segment: Hashable, Sendable {
        case day(Day)
        case blank([Day])
    }

    public var days: [Day]
    public var ideas: [EntityID]
    public var timeZone: String

    public init?(ledger: Ledger, rows: [LedgerRow], plans: [Plan]) {
        guard let startsOn = ledger.startsOn, let endsOn = ledger.endsOn, let span = LocalClock.days(from: startsOn, to: endsOn), span >= 0 else { return nil }
        let zone = ledger.timeZone ?? TimeZone.current.identifier
        timeZone = zone
        let scheduled = plans.filter { $0.deletedAt == nil && $0.startDate != nil }
        let scheduledIds = Set(scheduled.map(\.id))
        ideas = plans.filter { $0.deletedAt == nil && $0.startDate == nil }.sorted { $0.createdAt < $1.createdAt }.map(\.id)

        var linked: [EntityID: [LedgerRow]] = [:]
        var entries: [String: [(order: Order, item: Item, rows: [LedgerRow])]] = [:]
        for row in rows {
            if let planId = row.planId, scheduledIds.contains(planId) {
                linked[planId, default: []].append(row)
            } else {
                let date = LocalClock.string(row.occurredAt, in: TimeZone(identifier: row.timeZone) ?? .current)
                entries[date, default: []].append((Order(rank: 1, instant: row.occurredAt, created: row.occurredAt), .expense(row.id), [row]))
            }
        }
        for plan in scheduled {
            guard let planStart = plan.startDate else { continue }
            let draft = plan.draft
            let rows = (linked[plan.id] ?? []).sorted { $0.occurredAt < $1.occurredAt }
            let start = draft.startInstant(defaultTimeZone: zone)
            entries[planStart, default: []].append((Order(rank: start == nil ? 0 : 1, instant: start ?? plan.createdAt, created: plan.createdAt),
                                                          .plan(plan.id, linked: rows.map(\.id)), rows))
            if plan.kind.isTransport, let endDate = plan.endDate, endDate != plan.startDate {
                let arrival = draft.endInstant(defaultTimeZone: zone)
                entries[endDate, default: []].append((Order(rank: arrival == nil ? 0 : 1, instant: arrival ?? plan.createdAt, created: plan.createdAt), .arrival(plan.id), []))
            }
            guard plan.kind == .lodging, let startDate = plan.startDate, let endDate = plan.endDate,
                  let nights = LocalClock.days(from: startDate, to: endDate), nights > 0 else { continue }
            for offset in 1..<nights {
                guard let date = LocalClock.adding(days: offset, to: startDate) else { continue }
                entries[date, default: []].append((Order(rank: 2, instant: plan.createdAt, created: plan.createdAt), .night(plan.id, index: offset + 1, count: nights), []))
            }
            let checkout = draft.endInstant(defaultTimeZone: zone)
            entries[endDate, default: []].append((Order(rank: checkout == nil ? 0 : 1, instant: checkout ?? plan.createdAt, created: plan.createdAt), .checkout(plan.id), []))
        }

        let tripDates = (0...span).compactMap { LocalClock.adding(days: $0, to: startsOn) }
        days = Set(tripDates).union(entries.keys).sorted().map { date in
            let dayEntries = (entries[date] ?? []).sorted { $0.order < $1.order }
            let tripDay = LocalClock.days(from: startsOn, to: date).flatMap { (0...span).contains($0) ? $0 + 1 : nil }
            return Day(date: date, tripDay: tripDay, items: dayEntries.map(\.item), totals: LedgerRow.expenseTotals(dayEntries.flatMap(\.rows)))
        }
    }

    public func segments(expanded: Set<String>, keepOpen: String?) -> [Segment] {
        var segments: [Segment] = []
        var run: [Day] = []
        func flush() {
            if run.count >= 2, !run.contains(where: { expanded.contains($0.date) }) { segments.append(.blank(run)) } else { segments += run.map(Segment.day) }
            run = []
        }
        for day in days {
            if day.isBlank, day.date != keepOpen {
                run.append(day)
            } else {
                flush()
                segments.append(.day(day))
            }
        }
        flush()
        return segments
    }

    struct Order: Comparable {
        var rank: Int
        var instant: Date
        var created: Date

        static func < (lhs: Order, rhs: Order) -> Bool {
            (lhs.rank, lhs.instant, lhs.created) < (rhs.rank, rhs.instant, rhs.created)
        }
    }
}

extension Journey.Day {
    public var isBlank: Bool {
        tripDay != nil && items.allSatisfy { if case .night = $0 { true } else { false } }
    }
}
