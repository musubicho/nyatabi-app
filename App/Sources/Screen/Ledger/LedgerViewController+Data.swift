import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func configureDataSource() {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configureCell(cell, item) }
        let header = headerRegistration()
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func configureCell(_ cell: UICollectionViewListCell, _ item: Item) {
        cell.configurationUpdateHandler = nil
        switch item {
        case .receipt(let id):
            guard let receipt = receipts.first(where: { $0.receipt.id == id }) else { return }
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Receipt · \(ExpenseDates.label(receipt.receipt.createdAt, nil))")
            content.secondaryText = receipt.title
            content.image = MusubiIcon.uiImage(for: "doc.text.viewfinder")
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        case .groupChat:
            configureGroupChat(cell)
            return
        case .balance:
            cell.contentConfiguration = UIHostingConfiguration { headerCard }.margins(.all, 0)
            cell.backgroundConfiguration = .clear()
            cell.accessories = []
            return
        case .filterSpacer:
            cell.contentConfiguration = UIHostingConfiguration { Color.clear.frame(height: ExpenseFilterBar.height) }.margins(.all, 0)
            cell.backgroundConfiguration = .clear()
            cell.accessories = []
            return
        case .filterResult:
            let summary = ExpenseFilter.summary(Array(rows.values), rates: rates, target: settlement.currency.isEmpty ? total.currency : settlement.currency)
            cell.contentConfiguration = UIHostingConfiguration {
                FilterResultView(summary: summary) { [weak self] in self?.filterBar.clear() }
            }.margins(.vertical, 0).margins(.horizontal, 0)
            cell.backgroundConfiguration = .clear()
            cell.accessories = []
            return
        case .empty:
            configureEmptyCell(cell)
            return
        case .expense(let id), .transfer(let id):
            guard let row = rows[id] else { return }
            if journey != nil, !filter.isActive, tripView != .ledger {
                cell.contentConfiguration = UIHostingConfiguration { ExpenseRowView(row: row, leadsWithTime: true) }.margins(.vertical, 10).margins(.leading, Spacing.m)
            } else {
                cell.contentConfiguration = UIHostingConfiguration { ExpenseRowView(row: row) }.margins(.vertical, 10).margins(.leading, Spacing.m)
            }
            cell.configurationUpdateHandler = Self.cardBackground
            cell.accessories = []
        default:
            configureJourneyCell(cell, item)
            cell.configurationUpdateHandler = Self.cardBackground
            cell.accessories = []
        }
    }

    private func configureEmptyCell(_ cell: UICollectionViewListCell) {
        if filter.isActive {
            cell.contentConfiguration = UIHostingConfiguration {
                ContentUnavailableView {
                    Label("No matching expenses", musubi: "line.3.horizontal.decrease.circle", size: 56)
                } actions: {
                    Button("Clear Filters") { [weak self] in self?.filterBar.clear() }
                }
            }
        } else {
            let nearest = allRows.isEmpty ? nil : nearestSpentMonth
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(spacing: Spacing.s) {
                    VStack(spacing: Spacing.s) {
                        Image(.mascot).resizable().scaledToFit().frame(width: 112, height: 112).accessibilityHidden(true)
                        Text(allRows.isEmpty ? "No expenses yet" : "No expenses this month").font(.system(.title3, design: .rounded, weight: .bold))
                        if let nearest {
                            Text("Last spending was in \(nearest.name): \(nearest.total.formatted)").font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            Text(AISource.isEnabled ? "Say an expense below or snap a receipt, and I'll record it." : "Tap Add Expense to record one.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if let nearest {
                        Button(String(localized: "View \(nearest.name)")) { [weak self] in self?.showMonth(nearest.month) }
                            .buttonStyle(.capsule(.primary)).controlSize(.small)
                            .accessibilityIdentifier("ledger-nearest-month")
                            .padding(.top, Spacing.xs)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.xl)
            }
        }
        cell.backgroundConfiguration = .clear()
        cell.accessories = []
    }

    private func headerRegistration() -> UICollectionView.SupplementaryRegistration<UICollectionViewListCell> {
        UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] view, _, indexPath in
            if let content = journeyHeader(for: dataSource.sectionIdentifier(for: indexPath.section)) {
                view.contentConfiguration = content.margins(.horizontal, Spacing.xs).margins(.top, Spacing.m).margins(.bottom, Spacing.s)
                return
            }
            guard case .day(let day) = dataSource.sectionIdentifier(for: indexPath.section) else {
                view.contentConfiguration = nil
                return
            }
            let tripDay = Calendar.current.date(from: day).flatMap { TripDay(startsOn: ledger.startsOn, endsOn: ledger.endsOn, on: $0) }?.index
            view.contentConfiguration = UIHostingConfiguration { DayHeaderView(day: day, rows: rows.values.filter { $0.day == day }, tripDay: tripDay) }
                .margins(.horizontal, Spacing.xs).margins(.top, Spacing.m).margins(.bottom, Spacing.s)
        }
    }

    func loadMyParticipant() {
        let store = AppServices.store
        myParticipantId = try? store.writer.read { db in
            try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == store.actorId.description)
                .fetchOne(db)?.participantId
        }
    }

    func observe() {
        let store = AppServices.store
        observations.append(ValueObservation.tracking { [ledger] db in
            try LedgerStore.receipts(db, ledgerId: ledger.id)
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] receipts in
            self?.receipts = receipts
            self?.applyFilter()
        })
        observeStats()
        observeGroupChat()
        observations.append(store.observeLedgerRows(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] rows in
            guard let self else { return }
            allRows = rows
            if !didSelectInitialMonth {
                didSelectInitialMonth = true
                selectedMonth = LedgerMonth.initial(rows, archivedAt: ledger.archivedAt, now: Date(), in: HomePicker.zone(of: ledger))
                observeStats()
            }
            applyFilter()
            reloadBalance()
        })
        observeJourney()
        observeChecklistPeople()
        observations.append(ValueObservation.tracking { [ledger] db in
            try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db)
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] participants in
            guard let self else { return }
            self.participants = participants
            if ledger.isTrip { applyFilter() }
            reloadBalance()
        })
        observations.append(store.observeSettlement(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] settlement in
            self?.settlement = settlement
            self?.applyFilter()
            self?.reloadBalance()
        })
    }

    func applyFilter(animated: Bool = true) {
        refreshJourney(rows: allRows)
        let shown = filter.isActive ? allRows.filter { filter.matches($0, me: myParticipantId) } : tripView == .ledger ? allRows : rowsInSelectedMonth(allRows)
        rows = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) })
        filterBar.options = ExpenseFilterBar.Options(
            members: settlement.rows.map { ($0.participantId, $0.participantName) },
            categories: Dictionary(grouping: allRows.filter { $0.kind == .expense }) { $0.category ?? ExpenseFilter.uncategorized }
                .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key),
            days: Array(Set(allRows.map(\.day))).sorted { $0.dayOrder > $1.dayOrder },
            hasMe: myParticipantId != nil
        )
        filterBar.layers = ledger.isTrip && tripView != .ledger ? layers : nil
        applySnapshot(shown, animated: animated)
    }

    func applySnapshot(_ rows: [LedgerRow], animated: Bool = true) {
        if journey != nil, journeyScrollAnchor == nil, journeyRevealTarget == nil { captureJourneyAnchor() }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !pastOnly {
            snapshot.appendSections([.summary])
            snapshot.appendItems([.balance] + (groupChat == nil ? [] : [.groupChat]) + [.filterSpacer], toSection: .summary)
        }
        let unprocessed = pastOnly ? [] : receipts.filter { $0.receipt.isUnprocessed }.map { Item.receipt($0.receipt.id) }
        if !unprocessed.isEmpty {
            snapshot.appendSections([.receipts])
            snapshot.appendItems(unprocessed, toSection: .receipts)
        }
        let journey = tripView == .ledger ? nil : journey
        let status: [Item] = filter.isActive ? (rows.isEmpty ? [.filterResult, .empty] : [.filterResult]) : journey == nil && rows.isEmpty ? [.empty] : []
        if !status.isEmpty {
            snapshot.appendSections([.status])
            snapshot.appendItems(status, toSection: .status)
        }
        if !filter.isActive, let journey { appendJourney(journey, to: &snapshot) }
        let grouped = filter.isActive || journey == nil ? Dictionary(grouping: rows) { $0.day } : [:]
        for (day, dayRows) in grouped.sorted(by: { $0.key.dayOrder > $1.key.dayOrder }) {
            snapshot.appendSections([.day(day)])
            snapshot.appendItems(dayRows.map(\.item), toSection: .day(day))
        }
        let previous = dataSource.snapshot()
        snapshot.reloadSections(snapshot.sectionIdentifiers.filter { ![.summary, .receipts, .status].contains($0) && previous.sectionIdentifiers.contains($0) })
        let reconfigurable = ([Item.filterResult, .empty] + receipts.map { .receipt($0.receipt.id) }).filter { previous.indexOfItem($0) != nil && snapshot.indexOfItem($0) != nil }
        if !reconfigurable.isEmpty { snapshot.reconfigureItems(reconfigurable) }
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil) { [weak self] in
            self?.restoreJourneyAnchor()
            self?.positionFilterBar()
        }
    }
}

private extension LedgerRow {
    var item: LedgerViewController.Item { kind == .transfer ? .transfer(id) : .expense(id) }
}

private extension DateComponents {
    var dayOrder: (Int, Int, Int) { (year ?? 0, month ?? 0, day ?? 0) }
}
