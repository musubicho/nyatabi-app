import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    // A line typed in chat and recorded from the on-device prediction, with no assistant turn: the expense, entered by hand,
    // and an accepted expense card in the conversation. The card draws the live expense (ProposalPreview), so later edits show on it.
    @discardableResult
    public func recordQuickEntry(_ draft: ExpenseDraft, card: ExpenseProposal, conversationId: EntityID) throws -> (messageId: EntityID, expense: Expense) {
        var draft = draft
        draft.source = .manual
        let payload = String(decoding: try JSONEncoder().encode(card), as: UTF8.self)
        return try syncWrite { db in
            let expense = try Self.insertExpense(db, draft, actorId: actorId)
            let now = Date()
            let message = Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .complete, createdAt: now,
                                  updatedAt: now, kind: .proposal, payload: payload, proposalState: .accepted, expenseId: expense.id)
            try message.insert(db)
            try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [now, conversationId.description])
            return (message.id, expense)
        }
    }

    public func undoQuickEntry(messageId: EntityID) throws {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description) else { return }
            if let expenseId = message.expenseId { try Self.softDeleteExpense(db, id: expenseId, actorId: actorId) }
            try message.delete(db)
        }
    }
}
