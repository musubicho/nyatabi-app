import LedgerDomain
import UIKit

@MainActor protocol LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { get }
}

extension LedgerViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { [ledger.id] }
}

extension LedgerSettingsViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { [model.ledgerId] }
}

extension GroupChatViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { [ledger.id] }
}

extension ChatViewController: LedgerProtectedScreen {
    // Home history can contain answers about any previously unlocked ledger.
    // A ledger chat shows only its own ledger; "Quoting home chat" opens the Home chat, which asks for every locked ledger when pushed.
    var protectedLedgerIds: Set<EntityID> { session.scope.ledger.map { [$0.id] } ?? LedgerAccess.shared.protectedIds }
}

extension ChatsViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { LedgerAccess.shared.protectedIds }
}

extension ExpenseDetailViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { rootView.detail.map { [$0.expense.ledgerId] } ?? [] }
}

extension ReceiptResultViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { [ledger.id] }
}

extension AgentMemoryViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { LedgerAccess.shared.protectedIds }
}

extension StorageViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { LedgerAccess.shared.protectedIds }
}

extension BackupViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { LedgerAccess.shared.protectedIds }
}

#if DEBUG
extension DebugViewController: LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { LedgerAccess.shared.protectedIds }
}
#endif

extension UIViewController {
    var ledgerAccessIds: Set<EntityID> {
        var ids = (self as? any LedgerProtectedScreen)?.protectedLedgerIds ?? []
        for child in children { ids.formUnion(child.ledgerAccessIds) }
        if let presentedViewController { ids.formUnion(presentedViewController.ledgerAccessIds) }
        return ids
    }

    func withLedgerAccess(_ id: EntityID, perform action: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            guard await LedgerAccess.shared.require([id]) else { return }
            action()
        }
    }
}
