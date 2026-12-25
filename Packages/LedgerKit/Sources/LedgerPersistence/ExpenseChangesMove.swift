import Foundation
import GRDB
import LedgerDomain

// The ledger to move to is completed, or this user may only read it.
struct MoveTargetUnavailable: Error {}

extension ExpenseChangeMath {
    // The one other ledger with that name; the model copies the name the user said.
    static func moveTarget(_ db: Database, from ledgerId: EntityID, name: String?) throws -> Ledger {
        let key = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let matches = try Ledger.filter(Column("deletedAt") == nil && Column("id") != ledgerId.description).fetchAll(db)
            .filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key }
        guard matches.count == 1, let target = matches.first else { throw ProposalError.malformed(.expenseChangesCard) }
        guard try !LedgerStore.isLedgerReadOnly(db, ledgerId: target.id) else { throw MoveTargetUnavailable() }
        return target
    }
}

extension LedgerStore {
    // What moving that row's bill would do, so the card can ask about people missing in the target before accepting.
    public func expenseChangeMovePlan(messageId: EntityID, index: Int) throws -> MovePlan? {
        let pair: (EntityID, EntityID)? = try writer.read { db in
            let (_, proposal, ledgerId) = try Self.expenseChangesCard(db, messageId)
            guard proposal.changes.indices.contains(index), proposal.changes[index].op == .move,
                  let id = proposal.changes[index].expenseId.flatMap(EntityID.init),
                  let target = try? ExpenseChangeMath.moveTarget(db, from: ledgerId, name: proposal.changes[index].ledger) else { return nil }
            return (id, target.id)
        }
        guard let (id, target) = pair else { return nil }
        return try movePlan(expenseId: id, to: target)
    }
}
