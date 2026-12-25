import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func setMyReimbursement(expenseId: EntityID, amountMinor: Int64?) throws {
        try syncWrite { db in
            guard let expense = try Expense.fetchOne(db, key: expenseId.description), expense.deletedAt == nil,
                  let me = try Self.fetchMyParticipantId(db, ledgerId: expense.ledgerId, actorId: actorId) else {
                throw ExpenseStoreError.notFound(.reimbursement)
            }
            try Self.setReimbursement(db, expense: expense, participantId: me, amountMinor: amountMinor, actorId: actorId)
        }
    }

    static func setReimbursement(_ db: Database, expense: Expense, participantId: EntityID, amountMinor: Int64?, actorId: EntityID) throws {
        let amount = amountMinor ?? 0
        guard amount >= 0, amount <= (try fetchShare(db, expenseId: expense.id, participantId: participantId)) else { throw DomainError.invalidAmount }
        let now = Date()
        let live = try liveReimbursements(db, expenseId: expense.id, participantId: participantId)
        if amount == 0 {
            for var row in live {
                row.deletedAt = now
                row.updatedAt = now
                row.updatedBy = actorId
                row.version += 1
                try row.update(db)
                try SyncLog.touch(db, .expenseReimbursement, row.id)
            }
            return
        }
        if var row = live.first {
            row.amountMinor = amount
            row.currency = expense.currency
            row.updatedAt = now
            row.updatedBy = actorId
            row.version += 1
            try row.update(db)
            try SyncLog.touch(db, .expenseReimbursement, row.id)
            return
        }
        let row = ExpenseReimbursement(id: EntityID(), ledgerId: expense.ledgerId, expenseId: expense.id, participantId: participantId,
                                       amount: Money(minor: amount, currency: expense.currency), createdAt: now, updatedAt: now,
                                       version: 1, createdBy: actorId, updatedBy: actorId)
        try row.insert(db)
        try SyncLog.touch(db, .expenseReimbursement, row.id)
    }

    // Clamped to the current share: an edit after marking can shrink it.
    // A moved bill is a new row in the target ledger; only my own mark can follow it, since only I may write it.
    static func carryMyReimbursement(_ db: Database, from source: Expense, to target: Expense, actorId: EntityID) throws {
        guard let mine = try fetchMyParticipantId(db, ledgerId: source.ledgerId, actorId: actorId),
              let amount = try fetchReimbursements(db, expenseId: source.id)[mine], amount > 0,
              let targetMe = try fetchMyParticipantId(db, ledgerId: target.ledgerId, actorId: actorId) else { return }
        let share = try fetchShare(db, expenseId: target.id, participantId: targetMe)
        guard share > 0 else { return }
        try setReimbursement(db, expense: target, participantId: targetMe, amountMinor: min(amount, share), actorId: actorId)
    }

    public func reimbursements(expenseId: EntityID) throws -> [EntityID: Int64] {
        try writer.read { try Self.fetchReimbursements($0, expenseId: expenseId) }
    }

    static func fetchReimbursements(_ db: Database, expenseId: EntityID) throws -> [EntityID: Int64] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT r.participantId, r.amountMinor
            FROM expenseReimbursement r JOIN expense e ON e.id = r.expenseId
            WHERE r.expenseId = ? AND r.deletedAt IS NULL AND e.deletedAt IS NULL
            ORDER BY r.updatedAt DESC, r.id
            """, arguments: [expenseId.description])
        var result: [EntityID: Int64] = [:]
        for row in rows {
            let participant: EntityID = row["participantId"]
            guard result[participant] == nil else { continue }
            let clamped = min(row["amountMinor"] as Int64, try fetchShare(db, expenseId: expenseId, participantId: participant))
            if clamped > 0 { result[participant] = clamped }
        }
        return result
    }

    static func fetchShare(_ db: Database, expenseId: EntityID, participantId: EntityID) throws -> Int64 {
        try Int64.fetchOne(db, sql: """
            SELECT -SUM(je.amountMinor)
            FROM journalEntry je JOIN journalTx t ON t.id = je.txId
            WHERE t.sourceType = 'expense' AND t.sourceId = ? AND je.participantId = ? AND je.lineId IS NOT NULL
            """, arguments: [expenseId.description, participantId.description]) ?? 0
    }

    private static func liveReimbursements(_ db: Database, expenseId: EntityID, participantId: EntityID) throws -> [ExpenseReimbursement] {
        try ExpenseReimbursement
            .filter(Column("expenseId") == expenseId.description && Column("participantId") == participantId.description && Column("deletedAt") == nil)
            .order(Column("updatedAt").desc)
            .fetchAll(db)
    }
}
