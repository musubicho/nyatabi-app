import GRDB
import LedgerDomain
import SwiftUI
import UIKit

final class DoneLedgersViewController: UICollectionViewController {
    private var dataSource: UICollectionViewDiffableDataSource<Int, EntityID>!
    private var rows: [HomeRow] = []
    private var observation: AnyDatabaseCancellable?

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        title = String(localized: "Done")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .clear
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let row = row(at: indexPath), !row.isMembershipReadOnly else { return nil }
            let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, done in
                self?.confirmDeleteLedger(row)
                done(false)
            }
            let reopen = UIContextualAction(style: .normal, title: String(localized: "Reopen")) { [weak self] _, _, done in
                self?.reopen(row)
                done(false)
            }
            reopen.backgroundColor = .kin
            return UISwipeActionsConfiguration(actions: [delete, reopen])
        }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView.backgroundColor = Washi.background
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> { [unowned self] cell, _, id in
            guard let row = rows.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                HomeRowView(row: row)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
            }.margins(.vertical, 0).margins(.horizontal, Spacing.m)
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.listCell().updated(for: state)
                if !state.isHighlighted && !state.isSelected { background.backgroundColor = .cardBackground }
                cell.backgroundConfiguration = background
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
        let actorId = AppServices.actorId
        observation = ValueObservation.tracking { try HomeRow.fetchAll($0, actorId: actorId).filter { $0.ledger.archivedAt != nil } }.start(
            in: AppServices.store.writer,
            scheduling: .immediate,
            onError: { [weak self] error in self?.showError(error) },
            onChange: { [weak self] rows in self?.render(rows) }
        )
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        leaveIfEmpty()
    }

    private func render(_ rows: [HomeRow]) {
        self.rows = rows
        var snapshot = NSDiffableDataSourceSnapshot<Int, EntityID>()
        snapshot.appendSections([0])
        snapshot.appendItems(rows.map(\.id))
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { previous.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: viewIfLoaded?.window != nil)
        if viewIfLoaded?.window != nil { leaveIfEmpty() }
    }

    private func leaveIfEmpty() {
        guard rows.isEmpty, navigationController?.topViewController === self else { return }
        navigationController?.popViewController(animated: true)
    }

    private func row(at indexPath: IndexPath) -> HomeRow? {
        dataSource.itemIdentifier(for: indexPath).flatMap { id in rows.first { $0.id == id } }
    }

    private func reopen(_ row: HomeRow) {
        if LedgerAccess.shared.isLocked(row.id) {
            withLedgerAccess(row.id) { [weak self] in self?.reopen(row) }
            return
        }
        performLedgerChange { try AppServices.store.unarchiveLedger(id: row.id) }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let row = row(at: indexPath) else { return }
        navigationController?.pushViewController(LedgerViewController(ledger: row.ledger), animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let row = row(at: indexPath), !row.isMembershipReadOnly else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: String(localized: "Reopen"), image: MusubiIcon.uiImage(for: "arrow.uturn.backward")) { [weak self] _ in self?.reopen(row) },
                UIMenu(options: .displayInline, children: [
                    UIAction(title: row.ledger.isTrip ? String(localized: "Delete Trip") : String(localized: "Delete Ledger"), image: MusubiIcon.uiImage(for: "trash"), attributes: .destructive) { [weak self] _ in self?.confirmDeleteLedger(row) }
                ]),
            ])
        })
    }
}
