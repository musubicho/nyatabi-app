import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    @discardableResult
    public func saveSpokenExpense(payload: String, id: EntityID, ledgerId: EntityID, now: Date, timeZone: TimeZone) throws -> Expense {
        try syncWrite { db in
            if let saved = try Expense.fetchOne(db, key: id.description) { return saved }
            let proposal = try ExpenseProposal.decode(payload)
            let participants = try Participant
                .filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
                .order(Column("createdAt"))
                .fetchAll(db)
            var draft = try proposal.draft(ledgerId: ledgerId, participants: participants, now: now, timeZone: timeZone)
            draft.planId = proposal.matchPlan(in: try Self.fetchPlans(db, ledgerId: ledgerId))?.id
            return try insertReceiptExpense(db, draft, receipt: nil, hint: proposal.place, id: id)
        }
    }
}
