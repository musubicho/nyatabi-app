import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func setParticipantGuest(id: EntityID, isGuest: Bool) throws {
        try syncWrite { db in
            guard var participant = try Participant.fetchOne(db, key: id), participant.deletedAt == nil else { throw ProposalError.unknownMember(id.description) }
            participant.isGuest = isGuest
            participant.updatedAt = Date()
            participant.updatedBy = actorId
            participant.version += 1
            try participant.update(db)
            try SyncLog.touch(db, .participant, id)
        }
    }

    static func resolveNewGuests(_ db: Database, _ draft: ExpenseDraft, actorId: EntityID) throws -> ExpenseDraft {
        var draft = draft
        var people = try Participant.filter(Column("ledgerId") == draft.ledgerId.description && Column("deletedAt") == nil).fetchAll(db)
        let referenced = Set(draft.payments.map(\.participantId) + draft.lines.flatMap { $0.consumers.map(\.participantId) })
        var resolved: [EntityID: EntityID] = [:]
        for raw in draft.newGuests where referenced.contains(raw.id) {
            let guest = GuestDraft(id: raw.id, name: raw.name)
            guard !guest.name.isEmpty, resolved[guest.id] == nil else { throw ProposalError.invalidGuests }
            let matches = people.filter { $0.name.caseInsensitiveCompare(guest.name) == .orderedSame }
            guard matches.count <= 1 else { throw ProposalError.ambiguousMember(guest.name) }
            if let person = matches.first {
                resolved[guest.id] = person.id
            } else {
                let person = guest.participant(ledgerId: draft.ledgerId, actorId: actorId)
                try person.insert(db)
                try SyncLog.touch(db, .participant, person.id)
                people.append(person)
                resolved[guest.id] = person.id
            }
        }
        for index in draft.payments.indices {
            draft.payments[index].participantId = resolved[draft.payments[index].participantId] ?? draft.payments[index].participantId
        }
        for line in draft.lines.indices {
            for consumer in draft.lines[line].consumers.indices {
                let id = draft.lines[line].consumers[consumer].participantId
                draft.lines[line].consumers[consumer].participantId = resolved[id] ?? id
            }
        }
        draft.newGuests = []
        return draft
    }
}
