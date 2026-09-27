import Foundation
import GRDB

public struct Profile: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public var actorId: UUID
    public var displayName: String
    public var updatedAt: Date

    public static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy { .uppercaseString }
}

extension LedgerStore {
    public func profile() throws -> Profile? {
        try writer.read { try Profile.fetchOne($0, key: actorId.uuidString) }
    }

    public func setProfileName(_ name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        try writer.write { try Profile(actorId: actorId, displayName: name, updatedAt: Date()).save($0) }
    }

    static func backfillProfile(_ db: Database, actorId: UUID) throws {
        guard try Profile.fetchOne(db, key: actorId.uuidString) == nil else { return }
        let name = try String.fetchOne(db, sql: """
                SELECT p.name FROM member m
                JOIN participant p ON p.id = m.participantId
                JOIN ledger l ON l.id = m.ledgerId
                WHERE m.actorId = ? AND l.deletedAt IS NULL
                ORDER BY l.createdAt DESC LIMIT 1
                """, arguments: [actorId.uuidString])
        guard let name else { return }
        try Profile(actorId: actorId, displayName: name, updatedAt: Date()).insert(db)
    }
}
