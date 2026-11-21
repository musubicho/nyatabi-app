import UIKit

extension HomeViewController {
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let row = row(at: indexPath), !row.isMembershipReadOnly else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            var actions: [UIMenuElement] = [
                UIAction(title: String(localized: "Add Expense"), musubi: "square.and.pencil") { [weak self] _ in self?.writeManually(in: row.ledger) },
            ]
            if row.isOwner {
                actions.append(UIAction(title: String(localized: "Mark as Done"), musubi: "checkmark.seal") { [weak self] _ in self?.confirmArchive(row) })
            }
            actions.append(UIAction(title: row.ledger.isTrip ? String(localized: "Trip Settings") : String(localized: "Ledger Settings"), musubi: "gearshape") { [weak self] _ in self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: row.id), animated: true) })
            guard row.isOwner else { return UIMenu(children: actions) }
            actions.append(UIMenu(options: .displayInline, children: [
                UIAction(title: row.ledger.isTrip ? String(localized: "Delete Trip") : String(localized: "Delete Ledger"), musubi: "trash", attributes: .destructive) { [weak self] _ in self?.confirmDeleteLedger(row) }
            ]))
            return UIMenu(children: actions)
        })
    }
}
