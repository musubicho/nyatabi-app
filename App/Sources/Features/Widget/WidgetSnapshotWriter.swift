import AppDiagnostics
import GRDB
import LedgerDomain
import LedgerPersistence
import OSLog
import UIKit
import WidgetKit

@MainActor final class WidgetSnapshotWriter {
    static let shared = WidgetSnapshotWriter()
    nonisolated private static let log = Logger(subsystem: "dev.innei.musubicho", category: "widget")

    private var observation: AnyDatabaseCancellable?
    private var pending: Task<Void, Never>?

    func start() {
        TripActivityController.shared.start()
        guard observation == nil else { return refresh() }
        observation = DatabaseRegionObservation(tracking: .fullDatabase).start(
            in: AppServices.store.writer,
            onError: { error in
                Self.log.error("snapshot observation failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                Task { await NetworkDiagnostics.shared.record(.init("widget.observe"), phase: "failed", error: error) }
            },
            onChange: { [weak self] _ in Task { @MainActor in self?.refresh(after: .seconds(1)) } }
        )
        NotificationCenter.default.addObserver(forName: LedgerAccess.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func refresh(after delay: Duration = .zero) {
        pending?.cancel()
        let actorId = AppServices.actorId
        let pro = Self.pro
        let protected = LedgerAccess.shared.protectedIds
        let writer = AppServices.store.writer
        pending = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            do {
                let (snapshot, trip) = try await writer.read { db in
                    let now = Date()
                    let snapshot = try Self.build(db, actorId: actorId, pro: pro, protected: protected, now: now)
                    return (snapshot, try TripActivitySource.build(db, snapshot: snapshot, now: now))
                }
                if try WidgetStore.write(snapshot) { WidgetCenter.shared.reloadAllTimelines() }
                TripActivityController.shared.apply(trip)
            } catch {
                Self.log.error("snapshot failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                Task { await NetworkDiagnostics.shared.record(.init("widget.snapshot"), phase: "failed", error: error) }
            }
        }
    }

    private static var pro: WidgetSnapshot.Pro {
        let billing = BillingModel.shared
        guard billing.isPro else { return .init(active: false) }
        guard !DeveloperMode.isSandbox, !billing.ownsApp, billing.status?.lifetime != true else { return .init(active: true) }
        return .init(active: true, expiresAt: billing.status?.proExpiresAt)
    }

    nonisolated static func build(_ db: Database, actorId: EntityID, pro: WidgetSnapshot.Pro, protected: Set<EntityID>, now: Date) throws -> WidgetSnapshot {
        let rows = try HomeRow.fetchAll(db, actorId: actorId, now: now).filter { $0.ledger.archivedAt == nil && $0.ledger.deletedAt == nil }
        let activity = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.lastActivity.map { (row.id, $0) } })
        let order = HomePicker.choosable(rows.map(\.ledger), writable: Set(rows.filter { !$0.isReadOnly }.map(\.id)),
                                         open: Set(rows.filter(\.open).map(\.id)), activity: activity, now: now)
        let ledgers = try rows.map { row in
            try ledger(db, row: row, actorId: actorId, locked: protected.contains(row.id), now: now)
        }
        return WidgetSnapshot(pro: pro, autoOrder: order.map(\.id), ledgers: ledgers)
    }

    nonisolated private static func ledger(_ db: Database, row: HomeRow, actorId: EntityID, locked: Bool, now: Date) throws -> WidgetLedger {
        let ledger = row.ledger
        let zone = HomePicker.zone(of: ledger)
        let today = LocalClock.string(now, in: zone)
        let currency = row.total.currency.isEmpty ? ledger.settlementCurrency : row.total.currency
        var item = WidgetLedger(id: ledger.id, name: ledger.name, isTrip: ledger.isTrip, startsOn: ledger.startsOn, endsOn: ledger.endsOn,
                                timeZone: zone.identifier, currency: currency, locked: locked, day: today, month: String(today.prefix(7)))
        guard !locked else { return item }
        item.approximate = row.tone == .warning
        item.todayTotal = row.today.minor
        item.todayCount = row.todayCount
        item.monthTotal = row.month.minor
        item.total = row.total.minor
        item.latest = try latest(db, ledgerId: ledger.id, zone: zone, now: now)
        if let net = row.net, net.minor != 0 { item.balance = try balance(db, ledgerId: ledger.id, actorId: actorId, net: net) }
        if ledger.isTrip { item.plans = try plans(db, row.plans, ledger: ledger, today: today) }
        return item
    }

    nonisolated private static func latest(_ db: Database, ledgerId: EntityID, zone: TimeZone, now: Date) throws -> WidgetLedger.Latest? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        guard let row = try Row.fetchOne(db, sql: """
                SELECT e.merchant, e.currency, SUM(l.amountMinor) AS minor FROM expense e JOIN expenseLine l ON l.expenseId = e.id
                WHERE e.ledgerId = ? AND e.deletedAt IS NULL AND e.occurredAt >= ? AND e.occurredAt < ?
                GROUP BY e.id ORDER BY e.occurredAt DESC LIMIT 1
                """, arguments: [ledgerId.description, start, end]) else { return nil }
        return .init(title: row["merchant"], amount: Money(minor: row["minor"], currency: row["currency"]))
    }

    nonisolated private static func balance(_ db: Database, ledgerId: EntityID, actorId: EntityID, net: Money) throws -> WidgetLedger.Balance {
        let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledgerId)
        let me = try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == actorId.description).fetchOne(db)?.participantId
        let others = settlement.transfers.compactMap { transfer -> EntityID? in
            if transfer.from == me { return transfer.to }
            if transfer.to == me { return transfer.from }
            return nil
        }
        return .init(net: net, counterpart: others.first.map(settlement.name), others: max(0, others.count - 1))
    }

    nonisolated private static func plans(_ db: Database, _ plans: [Plan], ledger: Ledger, today: String) throws -> [WidgetPlan] {
        let fallback = HomePicker.zone(of: ledger).identifier
        let upcoming = plans.compactMap { plan -> (Plan, Date, String, String)? in
            guard plan.canceledAt == nil, plan.deletedAt == nil, let date = plan.startDate, let time = plan.startTime, date >= today,
                  let start = LocalClock.instant(date, time, plan.timeZone ?? fallback) else { return nil }
            return (plan, start, date, time)
        }
        .sorted { $0.1 < $1.1 }
        .prefix(12)
        let placeIds = upcoming.flatMap { [$0.0.placeId, $0.0.endPlaceId] }.compactMap(\.self).map(\.description)
        let names = Dictionary(try Place.filter(keys: placeIds).fetchAll(db).map { ($0.id, $0.name) }) { first, _ in first }
        return upcoming.map { plan, start, date, time in
            var route: String?
            if plan.kind.isTransport, let from = plan.placeId.flatMap({ names[$0] }), let to = plan.endPlaceId.flatMap({ names[$0] }) {
                route = "\(from) → \(to)"
            }
            return WidgetPlan(id: plan.id, kind: plan.kind, title: plan.title, start: start, localDate: date, localTime: time, route: route)
        }
    }
}
