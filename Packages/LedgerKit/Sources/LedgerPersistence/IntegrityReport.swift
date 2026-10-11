import Foundation
import GRDB
import LedgerDomain

public struct IntegrityReport: Sendable, Equatable {
    public var sqlite: [String]
    public var foreignKeys: Int
    public var unbalancedTransactions: Int
    public var syncDrift: [String]
}

extension LedgerStore {
    public func integrityReport() throws -> IntegrityReport {
        try writer.read { db in
            let sqlite = try String.fetchAll(db, sql: "PRAGMA integrity_check").filter { $0 != "ok" }
            let foreignKeys = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").count
            let unbalanced = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM (SELECT 1 FROM journalEntry GROUP BY txId, currency HAVING SUM(amountMinor) != 0)
                """) ?? 0
            return IntegrityReport(sqlite: sqlite, foreignKeys: foreignKeys, unbalancedTransactions: unbalanced, syncDrift: try SyncLog.drift(db))
        }
    }
}

extension SyncLog {
    // A discarded ledger is soft-deleted locally without a new action, so its rows legitimately differ from the log.
    static func drift(_ db: Database) throws -> [String] {
        let latest = try SyncAction.fetchAll(db, sql: """
            SELECT a.* FROM action a
            JOIN (SELECT entity, entityId, MAX(id) AS id FROM action WHERE \(notRefused) GROUP BY entity, entityId) m ON m.id = a.id
            WHERE a.ledgerId NOT IN (SELECT ledgerId FROM syncLedger WHERE state = 'discarded')
            ORDER BY a.entity, a.entityId
            """)
        return try latest.filter { try encode(snapshot(db, $0.entity, $0.entityId)) != $0.payload }
            .map { "\($0.entity.rawValue) \($0.entityId)" }
    }
}
