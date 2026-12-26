import LedgerDomain
import LedgerPersistence
import UIKit

extension UIViewController {
    func showError(_ error: Error, offersAISettings: Bool = false) {
        if showLedgerLimit(error) { return }
        let alert = UIAlertController(title: String(localized: "Couldn't finish"), message: NetworkFailure.message(error), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        if offersAISettings { alert.addLocalAISettings(from: self) }
        present(alert, animated: true)
    }

    @discardableResult
    func performLedgerChange(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            return true
        } catch {
            showError(error)
            return false
        }
    }

    // Marks a ledger done after unlocking it, asking first when balances are unsettled; done runs once it is marked.
    func confirmArchive(_ row: HomeRow, done: (@MainActor () -> Void)? = nil) {
        if LedgerAccess.shared.isLocked(row.id) {
            withLedgerAccess(row.id) { [weak self] in self?.confirmArchive(row, done: done) }
            return
        }
        let archive = { [weak self] in
            guard let self, performLedgerChange({ try AppServices.store.archiveLedger(id: row.id) }) else { return }
            Toast.show(String(localized: "“\(row.ledger.name)” is done")) {
                try AppServices.store.unarchiveLedger(id: row.id)
            }
            done?()
        }
        guard row.tone != .neutral else { return archive() }
        let alert = UIAlertController(title: String(localized: "There are unsettled balances"), message: String(localized: "“\(row.ledger.name)” isn't settled up: \(row.status). Mark it as done anyway?"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Mark as Done"), style: .default) { _ in archive() })
        present(alert, animated: true)
    }

    // Reopens a done ledger after unlocking it; a free plan at its ledger limit gets the paywall instead (showError).
    func reopenLedger(_ id: EntityID, done: (@MainActor () -> Void)? = nil) {
        if LedgerAccess.shared.isLocked(id) {
            withLedgerAccess(id) { [weak self] in self?.reopenLedger(id, done: done) }
            return
        }
        if performLedgerChange({ try AppServices.store.unarchiveLedger(id: id) }) { done?() }
    }

    func confirmDeleteLedger(_ row: HomeRow) {
        if LedgerAccess.shared.isLocked(row.id) {
            withLedgerAccess(row.id) { [weak self] in self?.confirmDeleteLedger(row) }
            return
        }
        let sheet = UIAlertController(title: String(localized: "Delete “\(row.ledger.name)”?"), message: row.ledger.isTrip ? String(localized: "The trip and its \(row.expenseCount) expenses will be removed. You can undo this.") : String(localized: "The ledger and its \(row.expenseCount) expenses will be removed. You can undo this."), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: row.ledger.isTrip ? String(localized: "Delete Trip") : String(localized: "Delete Ledger"), style: .destructive) { [weak self] _ in
            guard let self, performLedgerChange({ try AppServices.store.deleteLedger(id: row.id) }) else { return }
            Toast.show(String(localized: "Deleted “\(row.ledger.name)”")) {
                try AppServices.store.restoreLedger(id: row.id)
            }
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, animated: true)
    }
}
