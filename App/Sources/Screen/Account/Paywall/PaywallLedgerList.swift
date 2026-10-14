import LedgerPersistence
import UIKit

extension UIViewController {
    func showLedgerLimit(_ error: Error) -> Bool {
        guard error as? BillingAccessError == .ledgerLimit else { return false }
        let controller = PaywallViewController(context: .ledgerLimit)
        controller.sheetPresentationController?.prefersGrabberVisible = true
        present(controller, animated: true)
        return true
    }
}
