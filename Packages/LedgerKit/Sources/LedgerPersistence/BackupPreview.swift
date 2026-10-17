import Foundation
import GRDB
import LedgerDomain

public struct BackupLedgerPreview: Sendable, Equatable, Identifiable {
    public var id: EntityID
    public var name: String
    public var people: Int
    public var expenses: Int
    public var completed: Bool

    public init(id: EntityID, name: String, people: Int, expenses: Int, completed: Bool) {
        self.id = id
        self.name = name
        self.people = people
        self.expenses = expenses
        self.completed = completed
    }
}

extension BackupArchive {
    public static func ledgers(inPrepared directory: URL) throws -> [BackupLedgerPreview] {
        var config = Configuration()
        config.readonly = true
        let queue = try DatabaseQueue(path: directory.appendingPathComponent("ledger.sqlite").path, configuration: config)
        defer { try? queue.close() }
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT l.id, l.name, l.archivedAt IS NOT NULL AS completed,
                       (SELECT COUNT(*) FROM participant p WHERE p.ledgerId = l.id AND p.deletedAt IS NULL) AS people,
                       (SELECT COUNT(*) FROM expense e WHERE e.ledgerId = l.id AND e.deletedAt IS NULL) AS expenses
                FROM ledger l WHERE l.deletedAt IS NULL ORDER BY l.createdAt, l.id
                """).map { row in
                BackupLedgerPreview(id: row["id"], name: row["name"], people: row["people"], expenses: row["expenses"], completed: row["completed"])
            }
        }
    }
}
