import Foundation
import GRDB
import LedgerDomain

public enum ExpenseStoreError: Error, Equatable, Sendable, LocalizedError, CustomNSError {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable { case edit = 1, update, softDelete, restore, cashback, cashbackPayer, move, expensePlan, reimbursement }

    case notFound(Reason), versionConflict

    public static var errorDomain: String { "LedgerPersistence.ExpenseStoreError" }

    public var errorCode: Int {
        switch self {
        case .notFound(let reason): 1000 + reason.rawValue
        case .versionConflict: 1
        }
    }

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
            guard let expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound(.edit) }
            return EditableExpense(draft: try Self.storedDraft(db, expense), version: expense.version)
        }
    }

    @discardableResult
    public func updateExpense(id: EntityID, _ draft: ExpenseDraft, expectedVersion: Int64) throws -> Int64 {
        try syncWrite { db in try Self.updateExpense(db, id: id, draft, expectedVersion: expectedVersion, actorId: actorId) }
    }

    static func updateExpense(_ db: Database, id: EntityID, _ draft: ExpenseDraft, expectedVersion: Int64, actorId: EntityID) throws -> Int64 {
        guard var expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound(.update) }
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
        expense.includedTaxMinor = draft.includedTaxMinor
        if draft.planId != expense.planId {
            try Self.validatePlan(db, draft.planId, ledgerId: expense.ledgerId)
            expense.planId = draft.planId
        } else if let planId = expense.planId, (try? Self.validatePlan(db, planId, ledgerId: expense.ledgerId)) == nil {
            expense.planId = nil
        }
        try Self.replaceContents(db, &expense, draft, actorId: actorId)
        return expense.version
    }

    public func deleteExpense(id: EntityID) throws {
        try syncWrite { try Self.softDeleteExpense($0, id: id, actorId: actorId) }
    }

    public func restoreExpense(id: EntityID) throws {
        try syncWrite { try Self.restoreExpense($0, id: id, actorId: actorId) }
    }

    static func softDeleteExpense(_ db: Database, id: EntityID, actorId: EntityID) throws {
        guard var expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound(.softDelete) }
        expense.deletedAt = Date()
        expense.updatedAt = Date()
        expense.updatedBy = actorId
        expense.version += 1
        try expense.update(db)
        try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = 'expense' AND sourceId = ?", arguments: [id.description])
        try SyncLog.touch(db, .expense, id)
    }

    static func restoreExpense(_ db: Database, id: EntityID, actorId: EntityID) throws {
        guard var expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt != nil else { throw ExpenseStoreError.notFound(.restore) }
        let draft = try storedDraft(db, expense)
        expense.deletedAt = nil
        try replaceContents(db, &expense, draft, actorId: actorId)
    }

    @discardableResult
    public func setCashback(expenseId: EntityID, participantId: EntityID, cashback: Money?) throws -> Int64 {
        try syncWrite { db in try Self.setCashback(db, expenseId: expenseId, participantId: participantId, cashback: cashback, actorId: actorId) }
    }

    static func setCashback(_ db: Database, expenseId: EntityID, participantId: EntityID, cashback: Money?, actorId: EntityID) throws -> Int64 {
        if let cashback, cashback.minor <= 0 { throw DomainError.invalidAmount }
        guard var expense = try Expense.fetchOne(db, key: expenseId.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound(.cashback) }
        try db.execute(
            sql: "UPDATE expensePayment SET cashbackMinor = ?, cashbackCurrency = ? WHERE expenseId = ? AND participantId = ?",
            arguments: [cashback?.minor, cashback?.currency, expenseId.description, participantId.description]
        )
        guard db.changesCount == 1 else { throw ExpenseStoreError.notFound(.cashbackPayer) }
        expense.updatedAt = Date()
        expense.updatedBy = actorId
        expense.version += 1
        try expense.update(db)
        try SyncLog.touch(db, .expense, expenseId)
        return expense.version
    }

    public static func fetchRecentCards(_ db: Database, participantId: EntityID, limit: Int = 3) throws -> [PaymentCard] {
        struct Row: Decodable, FetchableRecord {
            var network: CardNetwork?
            var last4: String
        }
        return try Row.fetchAll(db, sql: """
            SELECT ep.cardNetwork AS network, ep.cardLast4 AS last4
            FROM expensePayment ep JOIN expense e ON e.id = ep.expenseId
            WHERE ep.cardLast4 IS NOT NULL AND e.deletedAt IS NULL AND ep.participantId IN (
                SELECT ? UNION
                SELECT other.participantId FROM member mine JOIN member other ON other.actorId = mine.actorId
                WHERE mine.participantId = ? AND mine.deletedAt IS NULL AND other.deletedAt IS NULL
            )
            GROUP BY ep.cardNetwork, ep.cardLast4
            ORDER BY MAX(e.occurredAt) DESC
            LIMIT ?
            """, arguments: [participantId.description, participantId.description, limit])
            .map { PaymentCard(network: $0.network, last4: $0.last4) }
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
                          consumers: consumers.filter { $0.lineId == line.id }.map { ConsumerDraft($0.participantId, weight: $0.weight, exactMinor: $0.exactMinor) },
                          refundedAt: line.refundedAt)
            },
            payments: payments.map { PaymentDraft($0.participantId, amountMinor: $0.amountMinor, method: $0.method, cardNetwork: $0.cardNetwork, cardLast4: $0.cardLast4, cashback: $0.cashback) },
            planId: expense.planId,
            includedTaxMinor: expense.includedTaxMinor
        )
    }

    private static func replaceContents(_ db: Database, _ expense: inout Expense, _ draft: ExpenseDraft, actorId: EntityID) throws {
        guard draft.ledgerId == expense.ledgerId else { throw ProposalError.ledgerUnavailable(.draftLedger) }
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
