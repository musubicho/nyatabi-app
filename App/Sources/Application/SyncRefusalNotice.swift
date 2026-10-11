import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor
enum SyncRefusalNotice {
    private static var waiting: [SyncRefusal] = []

    // Offline edits upload right at launch, so a refusal often arrives before any scene is active, and Toast drops it then.
    static func show(_ refusal: SyncRefusal) {
        guard !isActive else { return present(refusal) }
        waiting.append(refusal)
        guard waiting.count == 1 else { return }
        Task { @MainActor in
            if !isActive {
                for await _ in NotificationCenter.default.notifications(named: UIScene.didActivateNotification) where isActive { break }
            }
            let shown = waiting
            waiting = []
            shown.forEach(present)
        }
    }

    private static var isActive: Bool {
        UIApplication.shared.connectedScenes.contains { $0.activationState == .foregroundActive }
    }

    private static func present(_ refusal: SyncRefusal) {
        switch refusal.reason {
        case .notOwner:
            Toast.show(String(localized: "Only the owner can change the ledger settings"), detail: String(localized: "Your change was undone"), style: .failure)
        case .ledgerCompleted:
            let name = (try? AppServices.store.writer.read { try Ledger.fetchOne($0, key: refusal.ledgerId)?.name }) ?? nil
            Toast.show(name.map { String(localized: "“\($0)” has ended") } ?? String(localized: "This ledger has ended"),
                       detail: String(localized: "\(refusal.count) changes weren't saved"), style: .failure)
        }
    }
}
