import Foundation
import GRDB
import LedgerDomain

public struct LedgerRow: Hashable, Sendable, Decodable, FetchableRecord, Identifiable {
    public enum Kind: String, Hashable, Sendable, Decodable { case expense, transfer }

    public var id: EntityID
    public var kind: Kind
    public var merchant: String
    public var occurredAt: Date
    public var endsAt: Date?
    public var timeZone: String
    public var currency: String
    public var totalMinor: Int64
    public var payerNames: String
    public var consumerCount: Int
    public var presentCount: Int
    public var category: String?
    public var placeId: EntityID?
    public var placeName: String?
    public var placeBranch: String?
    public var placeAddress: String?
    public var planId: EntityID?
    private var payerParticipantIds: String
    private var consumerParticipantIds: String
    private var consumerNames: String

    public var total: Money { Money(minor: totalMinor, currency: currency) }
    public var payerIds: [EntityID] { Self.ids(payerParticipantIds) }
    public var consumerIds: [EntityID] { Self.ids(consumerParticipantIds) }
    public var treaterName: String? { treater(consumerCount: consumerCount, presentCount: presentCount, consumerNames: consumerNames) }

    public var day: DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        return calendar.dateComponents([.year, .month, .day], from: occurredAt)
    }

    private static func ids(_ joined: String) -> [EntityID] {
        joined.split(separator: ",").compactMap { EntityID(String($0)) }
    }

    public static func expenseTotals(_ rows: [LedgerRow]) -> [Money] {
        Dictionary(grouping: rows.filter { $0.kind == .expense }, by: \.currency)
            .map { Money(minor: $0.value.reduce(0) { $0 + $1.totalMinor }, currency: $0.key) }
            .sorted { $0.currency < $1.currency }
    }
}

func treater(consumerCount: Int, presentCount: Int, consumerNames: String) -> String? {
    consumerCount == 1 && presentCount > 1 ? consumerNames : nil
}

public struct BalanceRow: Hashable, Sendable, Decodable, FetchableRecord {
    public var participantId: EntityID
    public var participantName: String
    public var currency: String
    public var netMinor: Int64

    public var net: Money { Money(minor: netMinor, currency: currency) }
}

extension LedgerStore {
    static let payerAndConsumerColumnsSQL = """
            (SELECT COALESCE(group_concat(pp.name, ', '), '') FROM expensePayment ep
               JOIN participant pp ON pp.id = ep.participantId WHERE ep.expenseId = e.id) AS payerNames,
            (SELECT COALESCE(group_concat(ep.participantId, ','), '') FROM expensePayment ep
               WHERE ep.expenseId = e.id) AS payerParticipantIds,
            (SELECT COUNT(DISTINCT lc.participantId) FROM lineConsumer lc
               JOIN expenseLine l ON l.id = lc.lineId
               WHERE l.expenseId = e.id AND (lc.weight > 0 OR lc.exactMinor > 0)) AS consumerCount,
            (SELECT COALESCE(group_concat(DISTINCT lc.participantId), '') FROM lineConsumer lc
               JOIN expenseLine l ON l.id = lc.lineId
               WHERE l.expenseId = e.id AND (lc.weight > 0 OR lc.exactMinor > 0)) AS consumerParticipantIds,
            (SELECT COUNT(DISTINCT lc.participantId) FROM lineConsumer lc
               JOIN expenseLine l ON l.id = lc.lineId
               WHERE l.expenseId = e.id) AS presentCount,
            (SELECT COALESCE(group_concat(DISTINCT pc.name), '') FROM lineConsumer lc
               JOIN expenseLine l ON l.id = lc.lineId JOIN participant pc ON pc.id = lc.participantId
               WHERE l.expenseId = e.id AND (lc.weight > 0 OR lc.exactMinor > 0)) AS consumerNames
            """

    public func observeLedgers() -> ValueObservation<ValueReducers.Fetch<[Ledger]>> {
        ValueObservation.tracking { db in
            try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt").desc).fetchAll(db)
        }
    }

    public func observeLedgerRows(ledgerId: EntityID) -> ValueObservation<ValueReducers.Fetch<[LedgerRow]>> {
        ValueObservation.tracking { try Self.fetchLedgerRows($0, ledgerId: ledgerId) }
    }

    public static func fetchLedgerRows(_ db: Database, ledgerId: EntityID) throws -> [LedgerRow] {
        try LedgerRow.fetchAll(db, sql: """
                SELECT e.id, 'expense' AS kind, e.merchant, e.occurredAt, e.endsAt, e.timeZone, e.currency,
                  (SELECT COALESCE(SUM(amountMinor), 0) FROM expenseLine WHERE expenseId = e.id) AS totalMinor,
                  \(payerAndConsumerColumnsSQL),
                  e.category, COALESCE(p.id, CASE WHEN e.latitude BETWEEN -90 AND 90 AND e.longitude BETWEEN -180 AND 180 THEN e.id END) AS placeId, p.name AS placeName, p.branch AS placeBranch, p.address AS placeAddress, e.planId
                FROM expense e
                LEFT JOIN place p ON p.id = e.placeId
                WHERE e.ledgerId = ? AND e.deletedAt IS NULL
                UNION ALL
                SELECT tr.id, 'transfer', pf.name || ' → ' || pt.name, tr.occurredAt, NULL, ?, tr.currency, tr.amountMinor,
                  pf.name, tr.fromParticipantId, 0, tr.fromParticipantId || ',' || tr.toParticipantId, 0, '', NULL, NULL, NULL, NULL, NULL, NULL
                FROM transfer tr
                JOIN participant pf ON pf.id = tr.fromParticipantId
                JOIN participant pt ON pt.id = tr.toParticipantId
                WHERE tr.ledgerId = ? AND tr.deletedAt IS NULL
                ORDER BY occurredAt DESC
                """, arguments: [ledgerId.description, TimeZone.current.identifier, ledgerId.description])
    }

    public static func fetchCategories(_ db: Database, ledgerId: EntityID) throws -> [String] {
        try String.fetchAll(db, sql: """
                SELECT TRIM(category) AS name FROM expense
                WHERE ledgerId = ? AND deletedAt IS NULL AND TRIM(COALESCE(category, '')) != ''
                GROUP BY name ORDER BY COUNT(*) DESC, name
                """, arguments: [ledgerId.description])
    }

    public func observeBalances(ledgerId: EntityID) -> ValueObservation<ValueReducers.Fetch<[BalanceRow]>> {
        ValueObservation.tracking { try Self.fetchBalances($0, ledgerId: ledgerId) }
    }

    public static func fetchBalances(_ db: Database, ledgerId: EntityID) throws -> [BalanceRow] {
        try BalanceRow.fetchAll(db, sql: """
                SELECT je.participantId, p.name AS participantName, je.currency, SUM(je.amountMinor) AS netMinor
                FROM journalEntry je
                JOIN journalTx t ON t.id = je.txId
                JOIN participant p ON p.id = je.participantId
                WHERE t.ledgerId = ?
                GROUP BY je.participantId, je.currency
                ORDER BY p.name
                """, arguments: [ledgerId.description])
    }

    public func participants(ledgerId: EntityID) throws -> [Participant] {
        try writer.read { db in
            try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db)
        }
    }
}
