import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func observeJourney() {
        let store = AppServices.store
        observations.append(ValueObservation.tracking { [ledger] db in
            // Keep the EntityID key: with ledger.id.description GRDB tracks no ledger rows and date changes never arrive.
            (try Ledger.fetchOne(db, key: ledger.id),
             try LedgerStore.fetchPlans(db, ledgerId: ledger.id),
             try Place.filter(Column("ledgerId") == ledger.id.description).fetchAll(db))
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] ledger, plans, places in
            guard let self else { return }
            if let ledger { ledgerDidChange(to: ledger) }
            self.plans = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
            self.places = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
            applyFilter()
        })
    }

    func refreshJourney(rows: [LedgerRow]) {
        journey = Journey(ledger: ledger, rows: rows, plans: Array(plans.values))
    }

    func appendJourney(_ journey: Journey, to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        for day in journey.days {
            snapshot.appendSections([.journeyDay(day.date)])
            var items: [Item] = []
            for entry in day.items {
                switch entry {
                case .plan(let id, let linked): items.append(.plan(id)); items += linked.map { .linked($0) }
                case .expense(let id): items.append(rows[id]?.kind == .transfer ? .transfer(id) : .expense(id))
                case .checkout(let id): items.append(.checkout(id))
                case .night(let id, let index, _): items.append(.night(id, index))
                }
            }
            let daytimeEmpty = day.items.allSatisfy { if case .night = $0 { true } else { false } }
            if day.tripDay != nil, daytimeEmpty { items.append(.emptyDay(day.date)) }
            snapshot.appendItems(items, toSection: .journeyDay(day.date))
        }
        snapshot.appendSections([.ideas])
        snapshot.appendItems(journey.ideas.map { .idea($0) }, toSection: .ideas)
    }

    func journeyHeader(for section: Section?) -> UIHostingConfiguration<AnyView, EmptyView>? {
        let onAdd: (String?) -> (() -> Void)? = { [weak self] date in
            guard let self, !isReadOnly else { return nil }
            return { [weak self] in self?.addPlan(on: date) }
        }
        switch section {
        case .journeyDay(let date):
            guard let day = journey?.days.first(where: { $0.date == date }) else { return nil }
            return UIHostingConfiguration { AnyView(JourneyDayHeaderView(date: date, tripDay: day.tripDay, totals: day.totals, onAdd: onAdd(date))) }
        case .ideas:
            let count = journey?.ideas.count ?? 0
            return UIHostingConfiguration {
                AnyView(HStack(spacing: Spacing.s) {
                    Text("想去").foregroundStyle(Color(uiColor: .label))
                    if count > 0 { Text("\(count)") }
                    Spacer(minLength: 0)
                    if let add = onAdd(nil) {
                        Button(action: add) {
                            Image(systemName: "plus").font(.footnote.weight(.bold)).frame(width: 28, height: 28)
                                .background(Color.cardBackground, in: Circle())
                        }
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("添加想去的地方")
                    }
                }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary))
            }
        default:
            return nil
        }
    }

    func configureJourneyCell(_ cell: UICollectionViewListCell, _ item: Item) {
        let zone = journey?.timeZone ?? TimeZone.current.identifier
        func planRow(_ id: EntityID, _ variant: PlanRowView.Variant) {
            guard let plan = plans[id] else { cell.contentConfiguration = nil; return }
            cell.contentConfiguration = UIHostingConfiguration { [places] in PlanRowView(plan: plan, variant: variant, places: places, ledgerTimeZone: zone) }
                .margins(.vertical, 10).margins(.leading, Spacing.m)
        }
        switch item {
        case .plan(let id): planRow(id, .start)
        case .checkout(let id): planRow(id, .checkout)
        case .idea(let id): planRow(id, .idea)
        case .night(let id, let index):
            let count = plans[id].flatMap { plan in plan.startDate.flatMap { start in plan.endDate.flatMap { LocalClock.days(from: start, to: $0) } } } ?? index
            planRow(id, .night(index: index, count: count))
        case .linked(let id):
            guard let row = rows[id] else { cell.contentConfiguration = nil; return }
            let planDate = row.planId.flatMap { plans[$0]?.startDate }
            cell.contentConfiguration = UIHostingConfiguration { LinkedExpenseRowView(row: row, planDate: planDate) }
                .margins(.top, 2).margins(.bottom, 10).margins(.leading, Spacing.m)
        case .emptyDay(let date):
            let daytimeOnly = journey?.days.first { $0.date == date }?.items.isEmpty == false
            cell.contentConfiguration = UIHostingConfiguration { EmptyDayView(daytimeOnly: daytimeOnly) }.margins(.vertical, 8)
        default:
            cell.contentConfiguration = nil
        }
    }

    func selectJourneyItem(_ item: Item?) -> Bool {
        switch item {
        case .linked(let id):
            present(UINavigationController(rootViewController: ExpenseDetailViewController(expenseId: id, myParticipantId: myParticipantId)), animated: true)
        case .plan(let id), .idea(let id), .checkout(let id), .night(let id, _):
            openPlan(id)
        case .emptyDay(let date):
            addPlan(on: date)
        default:
            return false
        }
        return true
    }

    func positionJourneyOnce() {
        guard !didPositionJourney, !filter.isActive, let journey, let start = ledger.startsOn, let end = ledger.endsOn else { return }
        let today = LocalClock.string(Date(), in: TimeZone(identifier: journey.timeZone) ?? .current)
        guard let target = journeyTarget ?? (today < start ? start : today <= end ? today : nil) else { didPositionJourney = true; return }
        guard let section = dataSource.snapshot().indexOfSection(.journeyDay(target)) else { return }
        didPositionJourney = true
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: IndexPath(item: 0, section: section), at: .top, animated: false)
        collectionView.layoutIfNeeded()
        let header = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))
        let top = (header?.frame.minY ?? collectionView.contentOffset.y + collectionView.adjustedContentInset.top) - collectionView.adjustedContentInset.top - ExpenseFilterBar.height
        collectionView.setContentOffset(CGPoint(x: 0, y: max(-collectionView.adjustedContentInset.top, top)), animated: false)
    }
}
