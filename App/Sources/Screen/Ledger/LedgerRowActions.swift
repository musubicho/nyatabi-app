import LedgerDomain
import LedgerPersistence
import UIKit

extension LedgerViewController {
    func expenseSwipeActions(id: EntityID) -> UISwipeActionsConfiguration {
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, done in
            self?.deleteExpense(id: id)
            done(true)
        }
        delete.image = MusubiIcon.uiImage(for: "trash")?.withRenderingMode(.alwaysTemplate)
        let edit = UIContextualAction(style: .normal, title: String(localized: "Edit")) { [weak self] _, _, done in
            self?.editExpense(id: id)
            done(true)
        }
        edit.image = MusubiIcon.uiImage(for: "pencil")?.withRenderingMode(.alwaysTemplate)
        edit.backgroundColor = .kin
        return UISwipeActionsConfiguration(actions: [delete, edit])
    }

    func expenseMenu(id: EntityID) -> UIMenu {
        var actions: [UIMenuElement] = [
            UIAction(title: String(localized: "Edit"), image: MusubiIcon.uiImage(for: "pencil"), attributes: isReadOnly ? .disabled : []) { [weak self] _ in self?.editExpense(id: id) },
        ]
        if let placeId = rows[id]?.placeId {
            actions.append(UIAction(title: String(localized: "Show on Map"), image: MusubiIcon.uiImage(for: "map")) { [weak self] _ in self?.openMap(placeId: placeId, expenseId: id) })
        }
        actions.append(UIMenu(options: .displayInline, children: [
            UIAction(title: String(localized: "Delete"), image: MusubiIcon.uiImage(for: "trash"), attributes: isReadOnly ? [.destructive, .disabled] : .destructive) { [weak self] _ in self?.deleteExpense(id: id) },
        ]))
        return UIMenu(children: actions)
    }

    func editExpense(id: EntityID) {
        ExpenseForm.present(from: self, ledger: ledger, expenseId: id) { [weak self] previous in
            guard let self, let previous else { return }
            Toast.show(String(localized: "Changed")) {
                let current = try AppServices.store.editableExpense(id: id)
                try AppServices.store.updateExpense(id: id, previous.draft, expectedVersion: current.version)
            }
        }
    }

    func deleteExpense(id: EntityID) {
        let merchant = rows[id]?.merchant ?? String(localized: "this expense")
        do {
            try AppServices.store.deleteExpense(id: id)
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't delete"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return
        }
        Toast.show(String(localized: "Deleted “\(merchant)”"), merge: .deletedExpense(merchant)) {
            try AppServices.store.restoreExpense(id: id)
        }
    }

    func receiptMenu(id: EntityID) -> UIMenu {
        UIMenu(children: [
            UIAction(title: String(localized: "Discard Receipt"), image: MusubiIcon.uiImage(for: "trash"), attributes: .destructive) { [weak self] _ in
                self?.discardReceipt(id: id)
            },
        ])
    }
}
