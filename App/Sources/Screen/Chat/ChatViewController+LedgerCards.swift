import AppDiagnostics
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func activeLedgers() -> [Ledger] {
        (try? session.store.writer.read { db in
            try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).order(Column("createdAt").desc).fetchAll(db)
        }) ?? []
    }

    func retarget(_ message: Message, to ledger: Ledger) {
        do {
            try session.setTarget(message, ledgerId: ledger.id)
            placeLookups[message.id] = nil
            attachedPlaces[message.id] = nil
            placeOverrides[message.id] = nil
            planOverrides[message.id] = nil
        } catch { showFailure(String(localized: "Couldn't change it"), error) }
    }

    func acceptLedger(_ message: Message, proposal: LedgerProposal?) {
        let known = (try? session.store.profile()) != nil || proposal?.myName != nil
        let isTrip = proposal?.isTrip != false
        guard known else { return askName(isTrip: isTrip) { [weak self] name in self?.acceptLedger(message, myName: name, isTrip: isTrip) } }
        acceptLedger(message, myName: nil, isTrip: isTrip)
    }

    func acceptLedger(_ message: Message, myName: String?, isTrip: Bool) {
        Task {
            await session.syncCards()
            do { _ = try session.acceptLedger(message, myName: myName) } catch { showFailure(isTrip ? String(localized: "Couldn't create the trip") : String(localized: "Couldn't create the ledger"), error) }
        }
    }

    func askName(isTrip: Bool, _ completion: @escaping (String) -> Void) {
        let alert = UIAlertController(title: String(localized: "What should we call you?"), message: isTrip ? String(localized: "You'll be added as a member of the new trip.") : String(localized: "You'll be added as a member of the new ledger."), preferredStyle: .alert)
        alert.addTextField { $0.placeholder = String(localized: "Your name") }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak alert] _ in
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty { completion(name) }
        })
        present(alert, animated: true)
    }

    func revise() {
        composer.text = String(localized: "Change: ")
        composer.focusInput(true)
    }

    func openLedger(_ ledger: Ledger) {
        navigationController?.pushViewController(LedgerViewController(ledger: ledger), animated: true)
    }

    func showFailure(_ title: String, _ error: Error) {
        Task { await NetworkDiagnostics.shared.record(.init("chat.card"), phase: "failed", error: error) }
        if showLedgerLimit(error) { return }
        let alert = UIAlertController(title: title, message: NetworkFailure.message(error), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
