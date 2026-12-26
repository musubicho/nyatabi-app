import LedgerDomain
import SwiftUI
import UIKit

extension HomeViewController {
    func create(_ kind: CreateLedgerView.Kind) {
        do { try AppServices.store.requireLedgerSlot() }
        catch { showError(error); return }
        let me = try? AppServices.store.profile()
        let form = CreateLedgerView(kind: kind, me: me) { [weak self] input in
            let (ledger, _) = try AppServices.store.createLedger(
                name: input.name, type: input.cover ?? "", currency: input.currency, settlementCurrency: input.settlementCurrency, note: input.note,
                startsOn: input.startsOn, endsOn: input.endsOn, members: input.members, myName: input.myName)
            self?.dismiss(animated: true) { [weak self] in
                self?.openLedger(ledger)
            }
        }
        present(UIHostingController(rootView: form), animated: true)
    }

    func openLedger(_ ledger: Ledger, opensSettlement: Bool = false) {
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(LedgerViewController(ledger: ledger, opensSettlement: opensSettlement), animated: true)
    }

    func openShared(_ shared: ShareImport.Imported, from ledger: LedgerViewController) -> Bool {
        switch shared.landing {
        case .receipt(let receiptId, let note):
            let receipt = ReceiptResultViewController(ledger: shared.ledger, receiptId: receiptId, recognize: LedgerViewController.readsNewReceipts,
                                                      readOnly: false, note: note)
            ledger.navigationController?.pushViewController(receipt, animated: true)
            return true
        case .chat(let text, let places, let sources, let files):
            let beside = (ledger.navigationController as? NavigationController)?.spread?.rightRoot as? ChatViewController
            guard let chat = beside ?? (try? ChatViewController(ledger: shared.ledger)) else { return false }
            ledger.navigationController?.pushViewController(chat, animated: true)
            return chat.send(text, files: files, places: places, sources: sources)
        case .idea(let planId, _):
            Toast.show(String(localized: "Added to ideas")) {
                try AppServices.store.deletePlan(id: planId)
            }
            return true
        }
    }
}
