import Foundation
import GRDB
import LedgerDomain

public struct Profile: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public var actorId: EntityID
    public var displayName: String
    public var updatedAt: Date
    public var avatar: String?

}

extension LedgerStore {
    public func profile() throws -> Profile? {
        try writer.read { try Profile.fetchOne($0, key: actorId.description) }
    }

    public func setProfileName(_ name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        try writer.write { db in
            var profile = try Profile.fetchOne(db, key: actorId.description) ?? Profile(actorId: actorId, displayName: name, updatedAt: Date())
            profile.displayName = name
            profile.updatedAt = Date()
            try profile.save(db)
        }
    }

    public func setProfileAvatar(_ avatar: String?) throws {
        try syncWrite { db in
            guard var profile = try Profile.fetchOne(db, key: actorId.description) else { throw LedgerInputError.unknownMe }
            profile.avatar = avatar
            profile.updatedAt = Date()
            try profile.save(db)
            let mine = try EntityID.fetchAll(db, sql: """
                SELECT p.id FROM participant p
                JOIN ledger l ON l.id = p.ledgerId AND l.archivedAt IS NULL AND l.deletedAt IS NULL
                JOIN member m ON m.participantId = p.id AND m.actorId = ? AND m.deletedAt IS NULL
                LEFT JOIN syncLedger s ON s.ledgerId = p.ledgerId
                WHERE p.deletedAt IS NULL AND (s.state IS NULL OR s.state = 'active') AND p.avatar IS NOT ?
                """, arguments: [actorId.description, avatar])
            for id in mine { try Self.stampAvatar(db, id, avatar, actorId: actorId) }
        }
    }

    static func stampAvatar(_ db: Database, _ participantId: EntityID, _ avatar: String?, actorId: EntityID) throws {
        try db.execute(sql: "UPDATE participant SET avatar = ?, updatedAt = ?, updatedBy = ?, version = version + 1 WHERE id = ?",
                       arguments: [avatar, Date(), actorId.description, participantId.description])
        try SyncLog.touch(db, .participant, participantId)
    }

    static func profileAvatar(_ db: Database, actorId: EntityID) throws -> String? {
        try String.fetchOne(db, sql: "SELECT avatar FROM profile WHERE actorId = ?", arguments: [actorId.description])
    }

    static func adoptProfileName(_ db: Database, _ name: String, actorId: EntityID) throws {
        var profile = try Profile.fetchOne(db, key: actorId.description) ?? Profile(actorId: actorId, displayName: "", updatedAt: Date())
        guard profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        profile.displayName = name
        profile.updatedAt = Date()
        try profile.save(db)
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
