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
