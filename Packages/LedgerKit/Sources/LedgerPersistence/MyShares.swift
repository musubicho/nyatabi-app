import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public static func fetchMyParticipantId(_ db: Database, ledgerId: EntityID, actorId: EntityID) throws -> EntityID? {
        try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == actorId.description && Column("deletedAt") == nil)
            .fetchOne(db)?.participantId
    }

    public static func fetchShares(_ db: Database, ledgerId: EntityID, participantId: EntityID) throws -> [EntityID: Int64] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT t.sourceId AS expenseId, -SUM(je.amountMinor) AS share
            FROM journalEntry je
            JOIN journalTx t ON t.id = je.txId
            JOIN expense e ON e.id = t.sourceId
            WHERE t.ledgerId = ? AND t.sourceType = 'expense' AND e.deletedAt IS NULL
              AND je.participantId = ? AND je.lineId IS NOT NULL
            GROUP BY t.sourceId
            HAVING share != 0
            """, arguments: [ledgerId.description, participantId.description])
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["expenseId"] as EntityID, $0["share"] as Int64) })
    }

    public func myParticipantId(ledgerId: EntityID) throws -> EntityID? {
        try writer.read { try Self.fetchMyParticipantId($0, ledgerId: ledgerId, actorId: actorId) }
    }

    public func myShares(ledgerId: EntityID) throws -> [EntityID: Int64] {
        try writer.read { db in
            guard let me = try Self.fetchMyParticipantId(db, ledgerId: ledgerId, actorId: actorId) else { return [:] }
            return try Self.fetchShares(db, ledgerId: ledgerId, participantId: me)
        }
    }
}
