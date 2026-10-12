import GRDB
import LedgerDomain
import LedgerPersistence

struct ClipTripState: Equatable {
    var ledger: Ledger
    var rows: [LedgerRow]
    var settlement: Settlement
    var participants: [Participant]
    var me: EntityID?
    var shares: [EntityID: Int64]

    var balance: PersonalBalance? {
        me.map { PersonalBalance(transfers: settlement.transfers, me: $0) }
    }

    var myName: String? {
        participants.first { $0.id == me }?.name
    }

    func name(_ participantId: EntityID) -> String {
        participants.first { $0.id == participantId }?.name ?? settlement.name(participantId)
    }

    var splitParticipants: [EntityID] {
        participants.filter { !$0.isGuest }.map(\.id)
    }

    static func fetch(_ db: Database, ledgerId: EntityID, actorId: EntityID) throws -> ClipTripState? {
        guard let ledger = try Ledger.fetchOne(db, key: ledgerId.description) else { return nil }
        let me = try LedgerStore.fetchMyParticipantId(db, ledgerId: ledgerId, actorId: actorId)
        let participants = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
            .order(Column("createdAt"), Column("name")).fetchAll(db)
        return ClipTripState(
            ledger: ledger,
            rows: try LedgerStore.fetchLedgerRows(db, ledgerId: ledgerId),
            settlement: try LedgerStore.fetchSettlement(db, ledgerId: ledgerId),
            participants: participants,
            me: me,
            shares: try me.map { try LedgerStore.fetchShares(db, ledgerId: ledgerId, participantId: $0) } ?? [:]
        )
    }
}
