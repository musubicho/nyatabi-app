import GRDB
import LedgerDomain
import LedgerPersistence

struct GroupPeople {
    struct Mention: Hashable {
        var id: String
        var name: String
        var isAgent: Bool { id == GroupMessage.agentParticipantId }
    }

    var participants: [String: Participant] = [:]
    var me: String?

    static var agentName: String { String(localized: "Musubi") }

    static func load(ledgerId: EntityID) -> GroupPeople {
        let store = AppServices.store
        return (try? store.writer.read { db in
            let participants = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db)
            let me = try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == store.actorId.description).fetchOne(db)?.participantId
            return GroupPeople(participants: Dictionary(participants.map { ($0.id.description, $0) }, uniquingKeysWith: { $1 }), me: me?.description)
        }) ?? GroupPeople()
    }

    func name(of message: GroupMessage) -> String {
        message.isAgent ? Self.agentName : participants[message.senderParticipantId]?.name ?? message.senderName
    }

    func name(ofParticipant id: String) -> String? {
        id == GroupMessage.agentParticipantId ? Self.agentName : participants[id]?.name
    }

    func mentionsMe(_ message: GroupMessage) -> Bool { me.map(message.mentions.contains) ?? false }

    func mentionCandidates(matching query: String, includeAgent: Bool, limit: Int = 5) -> [Mention] {
        let matches: (String) -> Bool = { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        let agent = includeAgent && matches(Self.agentName) ? [Mention(id: GroupMessage.agentParticipantId, name: Self.agentName)] : []
        let members = participants.values
            .filter { $0.id.description != me && matches($0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { Mention(id: $0.id.description, name: $0.name) }
        return Array((agent + members).prefix(limit))
    }
}
