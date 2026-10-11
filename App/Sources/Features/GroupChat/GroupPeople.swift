import GRDB
import LedgerDomain
import LedgerPersistence

struct GroupPeople {
    var participants: [String: Participant] = [:]
    var me: String?

    static func load(ledgerId: EntityID) -> GroupPeople {
        let store = AppServices.store
        return (try? store.writer.read { db in
            let participants = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db)
            let me = try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == store.actorId.description).fetchOne(db)?.participantId
            return GroupPeople(participants: Dictionary(participants.map { ($0.id.description, $0) }, uniquingKeysWith: { $1 }), me: me?.description)
        }) ?? GroupPeople()
    }

    func name(of message: GroupMessage) -> String { participants[message.senderParticipantId]?.name ?? message.senderName }

    func mentionsMe(_ message: GroupMessage) -> Bool { me.map(message.mentions.contains) ?? false }
}
