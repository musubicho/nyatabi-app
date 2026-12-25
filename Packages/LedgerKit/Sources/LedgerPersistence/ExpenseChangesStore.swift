import Foundation
import GRDB
import LedgerDomain

public struct ExpenseChangeRow: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case reimburse, unreimburse, update, delete, cashback, refund, move, deleteTransfer
    }

    public var id: Int
    public var kind: Kind
    public var title: String
    public var category: String?
    public var occurredAt: Date?
    public var currency: String
    // reimburse: the amount marked; unreimburse: the mark removed; update: the new total; delete: the deleted total;
    // cashback: the cashback; deleteTransfer: the repayment.
    public var amount: Money?
    public var before: Money?
    public var myShareBefore: Int64?
    public var myShareAfter: Int64?
    public var wholeBill = false
    public var mySpendDelta: Int64 = 0
    public var problem: ExpenseChangesProposal.Problem?
    // move: the ledger the bill goes to.
    public var targetLedger: String?
}

public struct ExpenseChangePlan: Hashable, Sendable {
    public var rows: [ExpenseChangeRow]
    public var state: ProposalState?
    public var applied: Set<Int>
    public var skipped: [Int: ExpenseChangesProposal.Problem]
    public var undone: Bool
    public var undoSkipped: [Int]

    public enum RowStatus: Hashable, Sendable {
        case pending, applied, notChosen, undone
        case skipped(ExpenseChangesProposal.Problem)
        case notUndone
    }

    // What happened to one row once the card was answered; a dismissed card leaves every row pending.
    public func status(of id: Int) -> RowStatus {
        guard state == .accepted else { return .pending }
        if let problem = skipped[id] { return .skipped(problem) }
        guard applied.contains(id) else { return .notChosen }
        guard undone else { return .applied }
        return undoSkipped.contains(id) ? .notUndone : .undone
    }

    public func mySpendDelta(selected: Set<Int>) -> [String: Int64] {
        rows.filter { selected.contains($0.id) && $0.mySpendDelta != 0 }
            .reduce(into: [:]) { $0[$1.currency, default: 0] += $1.mySpendDelta }
    }
}

extension LedgerStore {
    public func expenseChangePlan(messageId: EntityID) throws -> ExpenseChangePlan {
        try writer.read { db in
            let (message, proposal, ledgerId) = try Self.expenseChangesCard(db, messageId)
            return try Self.plan(db, message: message, proposal: proposal, ledgerId: ledgerId, actorId: actorId)
        }
    }

    public func observeExpenseChangePlan(messageId: EntityID) -> ValueObservation<ValueReducers.Fetch<ExpenseChangePlan?>> {
        let actorId = actorId
        return ValueObservation.tracking { db in
            guard let (message, proposal, ledgerId) = try? Self.expenseChangesCard(db, messageId) else { return nil }
            return try Self.plan(db, message: message, proposal: proposal, ledgerId: ledgerId, actorId: actorId)
        }
    }

    @discardableResult
    // leavingOut: per move row, the people missing in the target the user chose to leave out.
    public func acceptExpenseChanges(messageId: EntityID, ledgerId: EntityID, selected: Set<Int>, leavingOut: [Int: Set<EntityID>] = [:]) throws -> ExpenseChangePlan {
        try syncWrite { db in
            let (message, card, cardLedger) = try Self.expenseChangesCard(db, messageId)
            guard message.proposalState == .pending, cardLedger == ledgerId else { throw ProposalError.notPending(.expenseChangesCard) }
            var proposal = card
            let outcome = try ExpenseChangesApplier(db: db, ledgerId: ledgerId, actorId: actorId, leavingOut: leavingOut).apply(proposal, selected: selected)
            proposal.outcome = outcome
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', payload = ?, updatedAt = ? WHERE id = ?",
                           arguments: [try proposal.encoded(), Date(), messageId.description])
            return try Self.plan(db, message: try Self.message(db, messageId), proposal: proposal, ledgerId: ledgerId, actorId: actorId)
        }
    }

    @discardableResult
    public func undoExpenseChanges(messageId: EntityID) throws -> ExpenseChangePlan {
        try syncWrite { db in
            let (message, card, ledgerId) = try Self.expenseChangesCard(db, messageId)
            guard message.proposalState == .accepted, var outcome = card.outcome, !outcome.undone else { throw ProposalError.notPending(.expenseChangesCard) }
            outcome.undoSkipped = try ExpenseChangesApplier(db: db, ledgerId: ledgerId, actorId: actorId).undo(outcome.undo)
            outcome.undone = true
            var proposal = card
            proposal.outcome = outcome
            try db.execute(sql: "UPDATE message SET payload = ?, updatedAt = ? WHERE id = ?", arguments: [try proposal.encoded(), Date(), messageId.description])
            return try Self.plan(db, message: try Self.message(db, messageId), proposal: proposal, ledgerId: ledgerId, actorId: actorId)
        }
    }

    private static func message(_ db: Database, _ id: EntityID) throws -> Message {
        guard let message = try Message.fetchOne(db, key: id.description) else { throw ProposalError.notPending(.expenseChangesCard) }
        return message
    }

    static func expenseChangesCard(_ db: Database, _ id: EntityID) throws -> (Message, ExpenseChangesProposal, EntityID) {
        let message = try message(db, id)
        guard message.kind == .expenseChanges, let payload = message.payload,
              let ledgerId = try Conversation.fetchOne(db, key: message.conversationId.description)?.ledgerId else {
            throw ProposalError.notPending(.expenseChangesCard)
        }
        return (message, try ExpenseChangesProposal.decode(payload), ledgerId)
    }

    private static func plan(_ db: Database, message: Message, proposal: ExpenseChangesProposal, ledgerId: EntityID, actorId: EntityID) throws -> ExpenseChangePlan {
        let planner = try ExpenseChangesPlanner(db: db, ledgerId: ledgerId, actorId: actorId, outcome: proposal.outcome)
        let rows = proposal.changes.enumerated().map { index, change in planner.row(index, change) }
        let outcome = proposal.outcome
        return ExpenseChangePlan(rows: rows, state: message.proposalState, applied: Set(outcome?.applied ?? []), skipped: outcome?.skipped ?? [:],
                                 undone: outcome?.undone ?? false, undoSkipped: outcome?.undoSkipped ?? [])
    }
}
