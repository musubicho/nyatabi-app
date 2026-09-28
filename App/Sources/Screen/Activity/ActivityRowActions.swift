import LedgerDomain
import LedgerPersistence
import UIKit

extension ActivityViewController {
    func expenseSwipeActions(id: EntityID) -> UISwipeActionsConfiguration {
        let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
            self?.deleteExpense(id: id)
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        let edit = UIContextualAction(style: .normal, title: "编辑") { [weak self] _, _, done in
            self?.editExpense(id: id)
            done(true)
        }
        edit.image = UIImage(systemName: "pencil")
        edit.backgroundColor = .kin
        return UISwipeActionsConfiguration(actions: [delete, edit])
    }

    func expenseMenu(id: EntityID) -> UIMenu {
        var actions: [UIMenuElement] = [
            UIAction(title: "编辑", image: UIImage(systemName: "pencil")) { [weak self] _ in self?.editExpense(id: id) },
        ]
        if let placeId = rows[id]?.placeId {
            actions.append(UIAction(title: "在地图中查看", image: UIImage(systemName: "map")) { [weak self] _ in self?.openMap(placeId: placeId) })
        }
        actions.append(UIMenu(options: .displayInline, children: [
            UIAction(title: "删除", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.deleteExpense(id: id) },
        ]))
        return UIMenu(children: actions)
    }

    func editExpense(id: EntityID) {
        ExpenseForm.present(from: self, ledger: ledger, expenseId: id) { [weak self] previous in
            guard let self, let previous else { return }
            UndoToast.show(in: navigationController?.view ?? view, message: "已修改") {
                let current = try AppServices.store.editableExpense(id: id)
                try AppServices.store.updateExpense(id: id, previous.draft, expectedVersion: current.version)
            }
        }
    }

    func deleteExpense(id: EntityID) {
        let merchant = rows[id]?.merchant ?? "这笔消费"
        do {
            try AppServices.store.deleteExpense(id: id)
        } catch {
            let alert = UIAlertController(title: "删除失败", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default))
            present(alert, animated: true)
            return
        }
        UndoToast.show(in: navigationController?.view ?? view, message: "已删除「\(merchant)」") {
            try AppServices.store.restoreExpense(id: id)
        }
    }
}
