import LedgerPersistence
import UIKit

@MainActor
enum DebugSpreadScenarios {
    static func open(_ id: String, from debug: UIViewController) -> Bool {
        guard id.hasPrefix("open-spread:"), let fixtures = DebugFixtures.load(store: AppServices.store) else { return false }
        let ledger = LedgerViewController(ledger: fixtures.ledger)
        debug.navigationController?.pushViewController(ledger, animated: false)
        let latest = try? AppServices.store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: fixtures.ledger.id).first }
        Task {
            try? await Task.sleep(for: .seconds(1))
            switch id.dropFirst("open-spread:".count) {
            case "expense": if let latest { ledger.openExpense(id: latest.id) }
            case "journey": ledger.openJourneyMap()
            case "map": ledger.navigationController?.pushViewController(LedgerMapViewController(ledgerId: fixtures.ledger.id), animated: true)
            case "group": ledger.navigationController?.pushViewController(GroupChatViewController(ledger: fixtures.ledger), animated: true)
            case "past": ledger.navigationController?.pushViewController(LedgerViewController(ledger: fixtures.ledger, pastOnly: true), animated: true)
            default: break
            }
        }
        return true
    }
}
