import Foundation
import GRDB
import LedgerDomain

public struct SettlementRow: Hashable, Sendable {
    public var participantId: EntityID
    public var participantName: String
    public var net: Money
}

public struct Settlement: Hashable, Sendable {
    public var currency: String
    public var rows: [SettlementRow]
    public var missingRates: [String]

    public init(currency: String, rows: [SettlementRow], missingRates: [String]) {
        self.currency = currency
        self.rows = rows
        self.missingRates = missingRates
    }

    public var transfers: [PlannedTransfer] {
        SettlementPlanner.plan(Dictionary(uniqueKeysWithValues: rows.map { ($0.participantId, $0.net.minor) }))
    }

    public func name(_ participantId: EntityID) -> String {
        rows.first { $0.participantId == participantId }?.participantName ?? ""
    }
}

extension LedgerStore {
    // Only rates written against the current settlement currency count; two devices adding the same rate leave two rows and the newest wins.
    static let currentRatesSQL = """
        SELECT r.* FROM exchangeRate r JOIN ledger l ON l.id = r.ledgerId
        WHERE r.ledgerId = ? AND r.base = l.settlementCurrency AND r.id = (
            SELECT n.id FROM exchangeRate n WHERE n.ledgerId = r.ledgerId AND n.base = r.base AND n.currency = r.currency
            ORDER BY n.updatedAt DESC, n.id DESC LIMIT 1)
        ORDER BY r.currency
        """

    public static func fetchRates(_ db: Database, ledgerId: EntityID) throws -> [ExchangeRate] {
        try ExchangeRate.fetchAll(db, sql: currentRatesSQL, arguments: [ledgerId.description])
    }

    public static func saveRate(_ db: Database, ledgerId: EntityID, currency: String, rate: Decimal, source: RateSource, asOf: String?, now: Date) throws {
        guard let base = try String.fetchOne(db, sql: "SELECT settlementCurrency FROM ledger WHERE id = ?", arguments: [ledgerId.description]) else { return }
        let existing = try ExchangeRate.filter(Column("ledgerId") == ledgerId.description && Column("base") == base && Column("currency") == currency)
            .order(Column("updatedAt").desc, Column("id").desc).fetchOne(db)
        let row = ExchangeRate(id: existing?.id ?? EntityID(), ledgerId: ledgerId, base: base, currency: currency, rate: rate, source: source, asOf: asOf, updatedAt: now)
        try row.save(db)
        try SyncLog.touch(db, .exchangeRate, row.id)
    }

    public static func fetchCurrenciesInUse(_ db: Database, ledgerId: EntityID) throws -> [String] {
        try String.fetchAll(db, sql: """
                SELECT DISTINCT je.currency FROM journalEntry je
                JOIN journalTx t ON t.id = je.txId
                WHERE t.ledgerId = ?
                ORDER BY je.currency
                """, arguments: [ledgerId.description])
    }

    public static func fetchSettlement(_ db: Database, ledgerId: EntityID) throws -> Settlement {
        guard let ledger = try Ledger.fetchOne(db, key: ledgerId.description) else {
            return Settlement(currency: "", rows: [], missingRates: [])
        }
        let target = ledger.settlementCurrency
        var rates = Dictionary(uniqueKeysWithValues: try fetchRates(db, ledgerId: ledgerId).map { ($0.currency, $0.rate) })
        rates[target] = 1
        var missing = Set<String>()
        var rows: [EntityID: SettlementRow] = [:]
        for balance in try fetchBalances(db, ledgerId: ledgerId) {
            var row = rows[balance.participantId] ?? SettlementRow(participantId: balance.participantId, participantName: balance.participantName, net: Money(minor: 0, currency: target))
            if let rate = rates[balance.currency] {
                row.net.minor += balance.net.converted(to: target, rate: rate).minor
            } else if balance.netMinor != 0 {
                missing.insert(balance.currency)
            }
            rows[balance.participantId] = row
        }
        return Settlement(
            currency: target,
            rows: rows.values.sorted { $0.participantName < $1.participantName },
            missingRates: missing.sorted()
        )
    }

    public func observeSettlement(ledgerId: EntityID) -> ValueObservation<ValueReducers.Fetch<Settlement>> {
        ValueObservation.tracking { try Self.fetchSettlement($0, ledgerId: ledgerId) }
    }

    public func setSettlementCurrency(ledgerId: EntityID, currency: String) throws {
        try syncWrite { db in
            try db.execute(
                sql: "UPDATE ledger SET settlementCurrency = ?, updatedAt = ?, updatedBy = ?, version = version + 1 WHERE id = ?",
                arguments: [currency, Date(), actorId.description, ledgerId.description]
            )
            try SyncLog.touch(db, .ledger, ledgerId)
        }
    }

    public func setRates(ledgerId: EntityID, _ rates: [String: Decimal], source: RateSource, asOf: String? = nil) throws {
        let now = clock()
        try syncWrite { db in
            for (currency, rate) in rates.sorted(by: { $0.key < $1.key }) {
                try Self.saveRate(db, ledgerId: ledgerId, currency: currency, rate: rate, source: source, asOf: asOf, now: now)
            }
        }
    }
}
