import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func activeLedgers() -> [Ledger] {
        (try? AppServices.store.writer.read { db in
            try Ledger.filter(Column("deletedAt") == nil && Column("archivedAt") == nil).order(Column("createdAt").desc).fetchAll(db)
        }) ?? []
    }

    func retarget(_ message: Message, to ledger: Ledger) {
        do {
            try session.setTarget(message, ledgerId: ledger.id)
            placeLookups[message.id] = nil
            placeOverrides[message.id] = nil
            planOverrides[message.id] = nil
        } catch { showFailure("没能修改", error) }
    }

    func acceptLedger(_ message: Message, proposal: LedgerProposal?) {
        let known = (try? AppServices.store.profile()) != nil || proposal?.myName != nil
        let noun = proposal?.isTrip == false ? "账本" : "旅行"
        guard known else { return askName(noun: noun) { [weak self] name in self?.acceptLedger(message, myName: name, noun: noun) } }
        acceptLedger(message, myName: nil, noun: noun)
    }

    func acceptLedger(_ message: Message, myName: String?, noun: String) {
        Task {
            await session.syncCards()
            do { _ = try session.acceptLedger(message, myName: myName) } catch { showFailure("没能创建\(noun)", error) }
        }
    }

    func askName(noun: String, _ completion: @escaping (String) -> Void) {
        let alert = UIAlertController(title: "怎么称呼你？", message: "新\(noun)会把你加为成员。", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "你的名字" }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "好", style: .default) { [weak alert] _ in
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty { completion(name) }
        })
        present(alert, animated: true)
    }

    func revise() {
        composer.text = "改一下："
        composer.focusInput(true)
    }

    func openLedger(_ ledger: Ledger) {
        navigationController?.pushViewController(LedgerViewController(ledger: ledger), animated: true)
    }

    func showFailure(_ title: String, _ error: Error) {
        if showLedgerLimit(error) { return }
        let alert = UIAlertController(title: title, message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }
}
