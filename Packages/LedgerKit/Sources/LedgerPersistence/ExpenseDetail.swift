import Foundation
import GRDB
import LedgerDomain

public struct ExpenseDetail: Hashable, Sendable {
    public struct Payment: Hashable, Sendable, Decodable, FetchableRecord {
        public var participantId: EntityID
        public var participantName: String
        public var participantAvatar: String?
        public var amountMinor: Int64
        public var method: String?
        public var cardNetwork: CardNetwork?
        public var cardLast4: String?
        public var cashbackMinor: Int64?
        public var cashbackCurrency: String?

        public var cashback: Money? {
            guard let cashbackMinor, let cashbackCurrency else { return nil }
            return Money(minor: cashbackMinor, currency: cashbackCurrency)
        }
    }

    public struct Share: Hashable, Sendable, Decodable, FetchableRecord {
        public var lineId: EntityID?
        public var participantId: EntityID
        public var participantName: String
        public var participantAvatar: String?
        public var owedMinor: Int64
    }

    public var expense: Expense
    public var lines: [ExpenseLine]
    public var payments: [Payment]
    public var shares: [Share]
    public var lineShares: [Share] = []
    public var treated: [Share] = []
    public var reimbursements: [EntityID: Int64] = [:]
    public var participantCount: Int
    public var settlementCurrency: String
    public var rate: Decimal?
    public var place: Place?
    public var placeQuery: String?
    public var isReadOnly = false

    public var total: Money { Money(minor: lines.reduce(0) { $0 + $1.amountMinor }, currency: expense.currency) }

    public var tax: Money? {
        let minor = lines.filter { $0.kind == .tax }.reduce(0) { $0 + $1.amountMinor } + (expense.includedTaxMinor ?? 0)
        return minor > 0 ? money(minor) : nil
    }

    public func money(_ minor: Int64) -> Money { Money(minor: minor, currency: expense.currency) }

    public func settled(_ minor: Int64) -> Money? {
        guard expense.currency != settlementCurrency, let rate else { return nil }
        return money(minor).converted(to: settlementCurrency, rate: rate)
    }
}

extension LedgerStore {
    public static func fetchExpenseDetail(_ db: Database, expenseId: EntityID) throws -> ExpenseDetail? {
        let id = expenseId
        guard let expense = try Expense.fetchOne(db, key: id), expense.deletedAt == nil,
              let ledger = try Ledger.fetchOne(db, key: expense.ledgerId) else { return nil }
        let lines = try ExpenseLine.filter(Column("expenseId") == id).order(Column("sortOrder")).fetchAll(db)
        let participantCount = try Participant
            .filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil)
            .fetchCount(db)
        let payments = try ExpenseDetail.Payment.fetchAll(db, sql: """
                SELECT ep.participantId, p.name AS participantName, p.avatar AS participantAvatar, ep.amountMinor, ep.method,
                       ep.cardNetwork, ep.cardLast4, ep.cashbackMinor, ep.cashbackCurrency
                FROM expensePayment ep JOIN participant p ON p.id = ep.participantId
                WHERE ep.expenseId = ?
                ORDER BY ep.amountMinor DESC, p.name
                """, arguments: [id])
        let shares = try ExpenseDetail.Share.fetchAll(db, sql: """
                SELECT je.participantId, p.name AS participantName, p.avatar AS participantAvatar, -SUM(je.amountMinor) AS owedMinor
                FROM journalEntry je
                JOIN journalTx t ON t.id = je.txId
                JOIN participant p ON p.id = je.participantId
                WHERE t.sourceType = 'expense' AND t.sourceId = ? AND je.lineId IS NOT NULL
                GROUP BY je.participantId
                HAVING owedMinor != 0
                ORDER BY owedMinor DESC, p.name
                """, arguments: [id])
        let lineShares = try ExpenseDetail.Share.fetchAll(db, sql: """
                SELECT je.lineId, je.participantId, p.name AS participantName, p.avatar AS participantAvatar,
                       -SUM(je.amountMinor) AS owedMinor
                FROM journalEntry je
                JOIN journalTx t ON t.id = je.txId
                JOIN participant p ON p.id = je.participantId
                WHERE t.sourceType = 'expense' AND t.sourceId = ? AND je.lineId IS NOT NULL
                GROUP BY je.lineId, je.participantId
                ORDER BY p.name, je.participantId
                """, arguments: [id])
        let treated = try ExpenseDetail.Share.fetchAll(db, sql: """
                SELECT NULL AS lineId, p.id AS participantId, p.name AS participantName, p.avatar AS participantAvatar, 0 AS owedMinor
                FROM participant p
                WHERE p.id IN (SELECT lc.participantId FROM lineConsumer lc JOIN expenseLine l ON l.id = lc.lineId
                               WHERE l.expenseId = ? AND lc.weight = 0 AND lc.exactMinor IS NULL)
                ORDER BY p.name, p.id
                """, arguments: [id]).filter { person in !shares.contains { $0.participantId == person.participantId } }
        let rate = try LedgerStore.fetchRates(db, ledgerId: ledger.id).first { $0.currency == expense.currency }?.rate
        var place = try expense.placeId.flatMap { try Place.fetchOne(db, key: $0.description) }
        if place == nil, let latitude = expense.latitude, let longitude = expense.longitude,
           (-90...90).contains(latitude), (-180...180).contains(longitude) {
            place = Place(id: expense.id, ledgerId: expense.ledgerId, name: String(localized: "Location recorded", bundle: .module), latitude: latitude,
                          longitude: longitude, provider: "gps", createdAt: expense.createdAt, updatedAt: expense.updatedAt)
        }
        return ExpenseDetail(
            expense: expense, lines: lines, payments: payments, shares: shares, lineShares: lineShares, treated: treated,
            reimbursements: try fetchReimbursements(db, expenseId: id),
            participantCount: participantCount,
            settlementCurrency: ledger.settlementCurrency, rate: rate, place: place, placeQuery: expense.placeQuery,
            isReadOnly: try isLedgerReadOnly(db, ledgerId: ledger.id)
        )
    }

    public func observeExpenseDetail(expenseId: EntityID) -> ValueObservation<ValueReducers.Fetch<ExpenseDetail?>> {
        ValueObservation.tracking { try Self.fetchExpenseDetail($0, expenseId: expenseId) }
    }
}
