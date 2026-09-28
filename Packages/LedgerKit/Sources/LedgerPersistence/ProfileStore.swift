import Foundation
import GRDB
import LedgerDomain

public struct Profile: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public var actorId: EntityID
    public var displayName: String
    public var updatedAt: Date

}

extension LedgerStore {
    public func profile() throws -> Profile? {
        try writer.read { try Profile.fetchOne($0, key: actorId.description) }
    }

    public func setProfileName(_ name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        try writer.write { try Profile(actorId: actorId, displayName: name, updatedAt: Date()).save($0) }
    }

    static func backfillProfile(_ db: Database, actorId: EntityID) throws {
        guard try Profile.fetchOne(db, key: actorId.description) == nil else { return }
        let name = try String.fetchOne(db, sql: """
                SELECT p.name FROM member m
                JOIN participant p ON p.id = m.participantId
                JOIN ledger l ON l.id = m.ledgerId
                WHERE m.actorId = ? AND l.deletedAt IS NULL
                ORDER BY l.createdAt DESC LIMIT 1
                """, arguments: [actorId.description])
        guard let name else { return }
        try Profile(actorId: actorId, displayName: name, updatedAt: Date()).insert(db)
    }
}
