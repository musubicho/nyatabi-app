import Foundation
import GRDB
import LedgerDomain

public enum ExpenseStoreError: Error, Equatable, Sendable, LocalizedError {
    case notFound, versionConflict

    public var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "This expense doesn't exist or was deleted", bundle: .module)
        case .versionConflict: String(localized: "This expense was changed elsewhere. Reopen it before editing.", bundle: .module)
        }
    }
}

public struct EditableExpense: Hashable, Sendable {
    public var draft: ExpenseDraft
    public var version: Int64
}

extension LedgerStore {
    public func editableExpense(id: EntityID) throws -> EditableExpense {
        try writer.read { db in
            guard let expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound }
            return EditableExpense(draft: try Self.storedDraft(db, expense), version: expense.version)
        }
    }

    @discardableResult
    public func updateExpense(id: EntityID, _ draft: ExpenseDraft, expectedVersion: Int64) throws -> Int64 {
        try syncWrite { db in
            guard var expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound }
            guard expense.version == expectedVersion else { throw ExpenseStoreError.versionConflict }
            expense.merchant = draft.merchant
            expense.note = draft.note
            expense.category = draft.category
            expense.occurredAt = draft.occurredAt
            expense.endsAt = draft.endsAt
            expense.timeZone = draft.timeZone
            expense.currency = draft.currency
            expense.originalCurrency = draft.original?.currency
            expense.originalMinor = draft.original?.minor
            if draft.planId != expense.planId {
                try Self.validatePlan(db, draft.planId, ledgerId: expense.ledgerId)
                expense.planId = draft.planId
            } else if let planId = expense.planId, (try? Self.validatePlan(db, planId, ledgerId: expense.ledgerId)) == nil {
                expense.planId = nil
            }
            try Self.replaceContents(db, &expense, draft, actorId: actorId)
            return expense.version
        }
    }

    public func deleteExpense(id: EntityID) throws {
        try syncWrite { db in
            guard var expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound }
            expense.deletedAt = Date()
            expense.updatedAt = Date()
            expense.updatedBy = actorId
            expense.version += 1
            try expense.update(db)
            try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = 'expense' AND sourceId = ?", arguments: [id.description])
            try SyncLog.touch(db, .expense, id)
        }
    }

    public func restoreExpense(id: EntityID) throws {
        try syncWrite { db in
            guard var expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt != nil else { throw ExpenseStoreError.notFound }
            let draft = try Self.storedDraft(db, expense)
            expense.deletedAt = nil
            try Self.replaceContents(db, &expense, draft, actorId: actorId)
        }
    }

    static func storedDraft(_ db: Database, _ expense: Expense) throws -> ExpenseDraft {
        let lines = try ExpenseLine.filter(Column("expenseId") == expense.id.description).order(Column("sortOrder")).fetchAll(db)
        let consumers = try LineConsumer.filter(lines.map(\.id.description).contains(Column("lineId"))).fetchAll(db)
        let payments = try ExpensePayment.filter(Column("expenseId") == expense.id.description).fetchAll(db)
        let location = expense.latitude.flatMap { latitude in
            expense.longitude.map { Location(latitude: latitude, longitude: $0, horizontalAccuracy: expense.horizontalAccuracy, source: expense.locationSource ?? .manual) }
        }
        return ExpenseDraft(
            ledgerId: expense.ledgerId, merchant: expense.merchant, note: expense.note, category: expense.category,
            occurredAt: expense.occurredAt, endsAt: expense.endsAt, timeZone: expense.timeZone, currency: expense.currency,
            original: expense.original, location: location, source: expense.source,
            lines: lines.map { line in
                LineDraft(kind: line.kind, name: line.name, quantity: line.quantity, unitMinor: line.unitMinor, amountMinor: line.amountMinor,
                          splitRule: line.splitRule,
                          consumers: consumers.filter { $0.lineId == line.id }.map { ConsumerDraft($0.participantId, weight: $0.weight, exactMinor: $0.exactMinor) })
            },
            payments: payments.map { PaymentDraft($0.participantId, amountMinor: $0.amountMinor, method: $0.method) },
            planId: expense.planId
        )
    }

    private static func replaceContents(_ db: Database, _ expense: inout Expense, _ draft: ExpenseDraft, actorId: EntityID) throws {
        guard draft.ledgerId == expense.ledgerId else { throw ProposalError.ledgerUnavailable }
        let draft = try resolveNewGuests(db, draft, actorId: actorId)
        let participantIds = try Participant
            .filter(Column("ledgerId") == expense.ledgerId.description && Column("deletedAt") == nil)
            .fetchAll(db).map(\.id)
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(participantIds), actorId: actorId, expenseId: expense.id)
        try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = 'expense' AND sourceId = ?", arguments: [expense.id.description])
        try ExpensePayment.filter(Column("expenseId") == expense.id.description).deleteAll(db)
        try ExpenseLine.filter(Column("expenseId") == expense.id.description).deleteAll(db)
        expense.updatedAt = Date()
        expense.updatedBy = actorId
        expense.version += 1
        try expense.update(db)
        for line in aggregate.lines { try line.insert(db) }
        for consumer in aggregate.consumers { try consumer.insert(db) }
        for payment in aggregate.payments { try payment.insert(db) }
        try aggregate.journalTx.insert(db)
        for entry in aggregate.entries { try entry.insert(db) }
        try SyncLog.touch(db, .expense, expense.id)
    }
}
