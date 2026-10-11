import LedgerDomain
import LedgerPersistence
import SwiftUI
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
        let store = AppServices.store
        let locked: UIMenuElement.Attributes = isReadOnly ? .disabled : []
        var changes: [UIMenuElement] = [
            UIAction(title: String(localized: "Edit"), image: MusubiIcon.uiImage(for: "pencil"), attributes: locked) { [weak self] _ in self?.editExpense(id: id) },
            UIAction(title: String(localized: "Duplicate"), image: MusubiIcon.uiImage(for: "doc.on.doc"), attributes: locked) { [weak self] _ in self?.duplicateExpense(id: id) },
        ]
        if (try? store.moveTargets(expenseId: id))?.contains(where: { $0.blocked == nil }) == true {
            changes.append(UIAction(title: String(localized: "Move to Ledger…"), image: MusubiIcon.uiImage(for: "folder"), attributes: locked) { [weak self] _ in self?.moveExpense(id: id) })
        }
        var links: [UIMenuElement] = []
        if let placeId = rows[id]?.placeId {
            links.append(UIAction(title: String(localized: "Show on Map"), image: MusubiIcon.uiImage(for: "map")) { [weak self] _ in self?.openMap(placeId: placeId, expenseId: id) })
        }
        if let receipt = try? store.expenseReceipts(expenseId: id).first {
            links.append(UIAction(title: String(localized: "View Receipt"), image: MusubiIcon.uiImage(for: "receipt")) { [weak self] _ in self?.showReceipt(receipt) })
        }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: changes),
            UIMenu(options: .displayInline, children: links),
            UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Delete"), image: MusubiIcon.uiImage(for: "trash"), attributes: isReadOnly ? [.destructive, .disabled] : .destructive) { [weak self] _ in self?.deleteExpense(id: id) },
            ]),
        ])
    }

    func expensePreview(id: EntityID) -> UIViewController? {
        let store = AppServices.store
        guard let detail = try? store.writer.read({ try LedgerStore.fetchExpenseDetail($0, expenseId: id) }) else { return nil }
        let card = ExpensePreviewCard(detail: detail, receiptCount: (try? store.expenseReceipts(expenseId: id).count) ?? 0)
        let controller = UIHostingController(rootView: card)
        controller.view.backgroundColor = .cardBackground
        let width = max(collectionView.bounds.width - Spacing.l * 2, 0)
        controller.preferredContentSize = controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        return controller
    }

    func openExpense(id: EntityID) {
        present(UINavigationController(rootViewController: ExpenseDetailViewController(expenseId: id, myParticipantId: myParticipantId)), animated: true)
    }

    func duplicateExpense(id: EntityID) {
        guard var draft = try? AppServices.store.editableExpense(id: id).draft else { return }
        draft.occurredAt = .now
        draft.endsAt = nil
        draft.planId = nil
        draft.source = .manual
        ExpenseForm.present(from: self, ledger: ledger, draft: draft)
    }

    func showReceipt(_ receipt: Receipt) {
        let controller = UIHostingController(rootView: ReceiptPreview(receipt: receipt))
        controller.modalPresentationStyle = .fullScreen
        present(controller, animated: true)
    }

    func moveExpense(id: EntityID) {
        let store = AppServices.store
        guard let detail = try? store.writer.read({ try LedgerStore.fetchExpenseDetail($0, expenseId: id) }) else { return }
        let summary = MoveExpenseSummary(
            merchant: detail.expense.merchant, category: detail.expense.category, total: detail.total, ledgerName: ledger.name,
            shareCount: detail.shares.count,
            carriesExtras: detail.expense.placeId != nil || (try? store.expenseReceipts(expenseId: id).isEmpty) == false
        )
        weak var sheet: UIViewController?
        let view = MoveExpenseSheet(expenseId: id, summary: summary) { [weak self] moved, target in
            sheet?.dismiss(animated: true) { self?.didMoveExpense(moved, to: target, currency: detail.expense.currency) }
        } onClose: {
            sheet?.dismiss(animated: true)
        }
        let controller = UIHostingController(rootView: view)
        controller.view.backgroundColor = .pageBackground
        sheet = controller
        present(controller, animated: true)
    }

    private func didMoveExpense(_ moved: MovedExpense, to target: Ledger, currency: String) {
        Toast.show(String(localized: "Moved to “\(target.name)”")) {
            try AppServices.store.undoMove(moved)
        }
        Task { _ = try? await ExpenseRateCompletion.ensure(currency: currency, ledgerId: target.id, from: self) }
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

extension LedgerViewController {
    func collectionView(_ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                        animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = (configuration.identifier as? String).flatMap({ EntityID($0) }) else { return }
        animator.preferredCommitStyle = .dismiss
        animator.addCompletion { [weak self] in self?.openExpense(id: id) }
    }
}
