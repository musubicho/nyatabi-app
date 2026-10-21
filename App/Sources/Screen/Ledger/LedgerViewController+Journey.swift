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
             try Place.filter(Column("ledgerId") == ledger.id.description).fetchAll(db),
             try LedgerStore.fetchPlanAlternatives(db, ledgerId: ledger.id))
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] ledger, plans, places, alternatives in
            guard let self else { return }
            if let ledger { ledgerDidChange(to: ledger) }
            self.plans = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
            self.alternatives = Dictionary(grouping: alternatives, by: \.planId)
            self.places = Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) })
            applyFilter()
            reloadBalance()
        })
    }

    func refreshJourney(rows: [LedgerRow]) {
        journey = Journey(ledger: ledger, rows: rows, plans: Array(plans.values))
    }

    private var blankSegments: [Journey.Segment] {
        guard let journey else { return [] }
        return journey.segments(expanded: expandedBlankRuns, keepOpen: LocalClock.string(Date(), in: TimeZone(identifier: journey.timeZone) ?? .current))
    }

    private func blankRun(startingOn date: String) -> [Journey.Day]? {
        for case .blank(let days) in blankSegments where days.first?.date == date { return days }
        return nil
    }

    func appendJourney(_ journey: Journey, to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        if !pastOnly { appendChecklist(to: &snapshot) }
        let cutoff = pastCutoff
        var foldedPast = false
        for segment in blankSegments {
            let isPast = cutoff.flatMap { cutoff in segment.firstDate.map { $0 < cutoff } } ?? false
            if pastOnly, !isPast { continue }
            if isPast, !pastOnly, !showsPastDays {
                if !foldedPast {
                    foldedPast = true
                    snapshot.appendSections([.pastDays])
                    snapshot.appendItems([.pastDays], toSection: .pastDays)
                }
                continue
            }
            guard case .day(let day) = segment else {
                if case .blank(let days) = segment, let first = days.first?.date {
                    snapshot.appendSections([.journeyBlank(first)])
                    snapshot.appendItems([.blankRun(first)], toSection: .journeyBlank(first))
                }
                continue
            }
            snapshot.appendSections([.journeyDay(day.date)])
            snapshot.appendItems(journeyItems(for: day), toSection: .journeyDay(day.date))
        }
        guard !pastOnly else { return }
        snapshot.appendSections([.ideas])
        snapshot.appendItems(journey.ideas.map { .idea($0) }, toSection: .ideas)
    }

    private func journeyItems(for day: Journey.Day) -> [Item] {
        var items: [Item] = []
        if layers.contains(.maps), journeyMapModel.day(day.date)?.located.isEmpty == false { items.append(.journeyMap(day.date)) }
        let spending = layers.contains(.spending)
        let shows = { [plans, layers] (id: EntityID) in plans[id].map { layers.contains(JourneyLayers.layer(for: $0.kind)) } ?? true }
        let expense = { [rows] (id: EntityID) in rows[id]?.kind == .transfer ? Item.transfer(id) : .expense(id) }
        for entry in day.items {
            switch entry {
            case .plan(let id, let linked):
                if shows(id) {
                    items.append(.plan(id))
                    items += alternativeItems(for: id)
                    if spending { items += linked.map { .linked($0) } }
                } else if spending {
                    items += linked.map(expense)
                }
            case .expense(let id): if spending { items.append(expense(id)) }
            case .checkout(let id): if layers.contains(.lodging) { items.append(.checkout(id)) }
            case .arrival(let id): if shows(id) { items.append(.arrival(id)) }
            case .night(let id, let index, _): if layers.contains(.lodging) { items.append(.night(id, index)) }
            }
        }
        if day.isBlank { items.append(.emptyDay(day.date)) }
        return items
    }

    func journeyHeader(for section: Section?) -> UIHostingConfiguration<AnyView, EmptyView>? {
        let onAdd: (String?) -> (() -> Void)? = { [weak self] date in
            guard let self, !isReadOnly else { return nil }
            return { [weak self] in self?.addPlan(on: date) }
        }
        switch section {
        case .journeyDay(let date):
            guard let day = journey?.days.first(where: { $0.date == date }) else { return nil }
            return UIHostingConfiguration { AnyView(JourneyDayHeaderView(date: date, tripDay: day.tripDay, totals: day.totals, onAdd: onAdd(date), onMap: { [weak self] in self?.openJourneyMap(date: date) })) }
        case .checklist:
            return UIHostingConfiguration {
                AnyView(Text("Up Next").foregroundStyle(Color(uiColor: .label)).frame(maxWidth: .infinity, alignment: .leading).font(.footnote.weight(.medium)))
            }
        case .ideas:
            let count = journey?.ideas.count ?? 0
            return UIHostingConfiguration {
                AnyView(HStack(spacing: Spacing.s) {
                    Text("Want to Go").foregroundStyle(Color(uiColor: .label))
                    if count > 0 { Text("\(count)") }
                    Spacer(minLength: 0)
                    if let add = onAdd(nil) {
                        Button(action: add) {
                            Image(systemName: "plus").font(.footnote.weight(.bold)).foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.capsule(.kin, circle: true)).controlSize(.small)
                        .accessibilityLabel("Add a place you want to go")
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
        case .journeyMap(let date):
            cell.contentConfiguration = JourneyMiniMapConfiguration(model: journeyMapModel, date: date) { [weak self] in
                self?.openJourneyMap(date: date)
            }
        case .plan(let id): planRow(id, .start)
        case .checkout(let id): planRow(id, .checkout)
        case .arrival(let id): planRow(id, .arrival)
        case .idea(let id): planRow(id, .idea)
        case .alternatives, .alternative: configureAlternativeCell(cell, item)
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
        case .blankRun(let date):
            guard let days = blankRun(startingOn: date) else { cell.contentConfiguration = nil; return }
            let stays = days.flatMap(\.items).compactMap { item -> String? in
                guard case .night(let id, _, _) = item else { return nil }
                return plans[id]?.title
            }
            cell.contentConfiguration = UIHostingConfiguration { BlankRunView(first: date, last: days.last?.date ?? date, count: days.count, stays: stays) }
                .margins(.vertical, 10)
        case .checklist(let item):
            configureChecklistCell(cell, item)
        case .pastDays:
            guard let summary = pastDaysSummary else { cell.contentConfiguration = nil; return }
            cell.contentConfiguration = UIHostingConfiguration { PastDaysRow(title: summary.title, detail: summary.detail) }
                .margins(.vertical, 12)
        default:
            cell.contentConfiguration = nil
        }
    }

    func selectJourneyItem(_ item: Item?) -> Bool {
        switch item {
        case .linked(let id):
            openExpense(id: id)
        case .plan(let id), .idea(let id), .checkout(let id), .arrival(let id), .night(let id, _):
            openPlan(id)
        case .emptyDay(let date):
            addPlan(on: date)
        case .alternatives(let planId):
            toggleAlternatives(planId)
        case .alternative(let id):
            openAlternative(id)
        case .blankRun(let date):
            expandedBlankRuns.formUnion(blankRun(startingOn: date)?.map(\.date) ?? [date])
            applyFilter()
        case .pastDays:
            navigationController?.pushViewController(LedgerViewController(ledger: ledger, pastOnly: true), animated: true)
        case .checklist(let item):
            selectChecklistItem(item)
        default:
            return false
        }
        return true
    }

    func reveal(date: String) {
        journeyTarget = date
        didPositionJourney = false
        positionJourneyOnce()
    }

    func positionJourneyOnce() {
        guard !didPositionJourney, !filter.isActive, journey != nil else { return }
        guard let target = journeyTarget else { didPositionJourney = true; return }
        if revealPastDay(target) { applyFilter(animated: false) }
        guard let section = dataSource.snapshot().indexOfSection(.journeyDay(target)) else { return }
        didPositionJourney = true
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: IndexPath(item: 0, section: section), at: .top, animated: false)
        collectionView.layoutIfNeeded()
        let header = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))
        let top = (header?.frame.minY ?? collectionView.contentOffset.y + collectionView.adjustedContentInset.top) - collectionView.adjustedContentInset.top - ExpenseFilterBar.height
        collectionView.setContentOffset(CGPoint(x: 0, y: max(-collectionView.adjustedContentInset.top, top)), animated: false)
    }

    func openJourneyMap(date: String? = nil, placeId: EntityID? = nil, expenseId: EntityID? = nil, companions: Bool = false) {
        captureJourneyAnchor()
        let controller = JourneyMapController.make(model: journeyMapModel, date: date, placeId: placeId, expenseId: expenseId, companions: companions) { [weak self] date, planId in
            guard let self else { return }
            journeyScrollAnchor = nil
            journeyRevealTarget = (date, planId)
            expandedBlankRuns.insert(date)
            _ = revealPastDay(date)
            applyFilter(animated: false)
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    func captureJourneyAnchor() {
        guard collectionView != nil, dataSource != nil else { return }
        let visible = collectionView.indexPathsForVisibleItems.sorted()
        for index in visible {
            guard let item = dataSource.itemIdentifier(for: index),
                  let frame = collectionView.layoutAttributesForItem(at: index)?.frame else { continue }
            if case .journeyMap = item { continue }
            journeyScrollAnchor = (item, frame.minY - collectionView.contentOffset.y)
            return
        }
    }

    func restoreJourneyAnchor() {
        defer { journeyScrollAnchor = nil }
        if let (date, planId) = journeyRevealTarget {
            journeyRevealTarget = nil
            let snapshot = dataSource.snapshot()
            guard let section = snapshot.indexOfSection(.journeyDay(date)) else { return }
            let items = snapshot.itemIdentifiers(inSection: .journeyDay(date))
            let row = planId.flatMap { id in items.firstIndex { item in
                switch item {
                case .plan(let candidate), .arrival(let candidate), .checkout(let candidate), .night(let candidate, _): candidate == id
                default: false
                }
            } } ?? 0
            guard !items.isEmpty else { return }
            collectionView.layoutIfNeeded()
            collectionView.scrollToItem(at: IndexPath(item: row, section: section), at: .top, animated: false)
            return
        }
        guard let (item, offset) = journeyScrollAnchor, !collectionView.isDragging, !collectionView.isDecelerating,
              let index = dataSource.indexPath(for: item) else { return }
        collectionView.layoutIfNeeded()
        guard let frame = collectionView.layoutAttributesForItem(at: index)?.frame else { return }
        let lower = -collectionView.adjustedContentInset.top
        let upper = max(lower, collectionView.contentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom)
        collectionView.setContentOffset(CGPoint(x: 0, y: min(upper, max(lower, frame.minY - offset))), animated: false)
    }
}
