#if DEBUG
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

@MainActor
enum PromoInvite {
    static var url: URL { AppServices.inviteURL(token: "promo") }

    static func members(_ ledgerId: EntityID) throws -> [InviteModel.MemberRow] {
        let me = AppServices.actorId
        return try AppServices.store.writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT m.actorId, m.role, p.name, p.avatar FROM member m JOIN participant p ON p.id = m.participantId
                WHERE m.ledgerId = ? AND m.deletedAt IS NULL ORDER BY m.createdAt
                """, arguments: [ledgerId.description]).map { row in
                let actor: EntityID = row["actorId"]
                return InviteModel.MemberRow(id: actor, name: row["name"], avatar: row["avatar"], isMe: actor == me,
                                             isOwner: (row["role"] as String?) == "owner")
            }
        }
    }

    nonisolated static func leave(_ store: LedgerStore, ledgerId: EntityID, actors: [EntityID]) throws {
        try store.writer.write { db in
            for actor in actors {
                try db.execute(sql: "DELETE FROM member WHERE ledgerId = ? AND actorId = ?", arguments: [ledgerId.description, actor.description])
            }
        }
    }
}
#endif
