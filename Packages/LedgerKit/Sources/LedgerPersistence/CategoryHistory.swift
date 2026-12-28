import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    // The category last given to an expense with this merchant, in any live ledger; case and surrounding spaces are ignored.
    public static func fetchLastCategory(_ db: Database, merchant: String) throws -> String? {
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return try String.fetchOne(db, sql: """
            SELECT e.category FROM expense e JOIN ledger l ON l.id = e.ledgerId
            WHERE e.deletedAt IS NULL AND l.deletedAt IS NULL AND e.category IS NOT NULL AND e.category != ''
              AND lower(trim(e.merchant)) = lower(?)
            ORDER BY e.updatedAt DESC, e.rowid DESC LIMIT 1
            """, arguments: [name])
    }
}
