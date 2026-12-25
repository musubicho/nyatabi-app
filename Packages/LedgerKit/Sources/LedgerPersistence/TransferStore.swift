import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    @discardableResult
    public func recordTransfer(ledgerId: EntityID, from: EntityID, to: EntityID, amount: Money, occurredAt: Date = Date(), note: String? = nil) throws -> Transfer {
        try syncWrite { db in
            try Self.insertTransfer(db, ledgerId: ledgerId, from: from, to: to, amount: amount, occurredAt: occurredAt, note: note, actorId: actorId)
        }
    }

    @discardableResult
    static func insertTransfer(_ db: Database, ledgerId: EntityID, from: EntityID, to: EntityID, amount: Money, occurredAt: Date, note: String?, actorId: EntityID,
                               id: EntityID = EntityID()) throws -> Transfer {
        guard amount.minor > 0 else { throw DomainError.invalidAmount }
        guard from != to else { throw DomainError.sameParticipant }
        let members = Set(try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db).map(\.id))
        for id in [from, to] where !members.contains(id) { throw DomainError.participantNotInLedger(id) }
        let now = Date()
        let transfer = Transfer(id: id, ledgerId: ledgerId, fromParticipantId: from, toParticipantId: to,
                                currency: amount.currency, amountMinor: amount.minor,
                                settlesCurrency: amount.currency, settlesMinor: amount.minor,
                                occurredAt: occurredAt, kind: .settlement, note: note,
                                createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        try transfer.insert(db)
        try insertJournal(db, for: transfer)
        try SyncLog.touch(db, .transfer, transfer.id)
        return transfer
    }

    static func insertJournal(_ db: Database, for transfer: Transfer) throws {
        let tx = JournalTx(id: EntityID(), ledgerId: transfer.ledgerId, sourceType: .transfer, sourceId: transfer.id, occurredAt: transfer.occurredAt)
        try tx.insert(db)
        try JournalEntry(id: EntityID(), txId: tx.id, participantId: transfer.fromParticipantId, currency: transfer.currency, amountMinor: transfer.amountMinor).insert(db)
        try JournalEntry(id: EntityID(), txId: tx.id, participantId: transfer.toParticipantId, currency: transfer.currency, amountMinor: -transfer.amountMinor).insert(db)
    }

    public func deleteTransfer(id: EntityID) throws {
        try syncWrite { db in try Self.deleteTransfer(db, id: id, actorId: actorId) }
    }

    static func deleteTransfer(_ db: Database, id: EntityID, actorId: EntityID) throws {
        try db.execute(sql: "UPDATE transfer SET deletedAt = ?, updatedAt = ?, updatedBy = ?, version = version + 1 WHERE id = ? AND deletedAt IS NULL",
                       arguments: [Date(), Date(), actorId.description, id.description])
        try db.execute(sql: "DELETE FROM journalTx WHERE sourceType = 'transfer' AND sourceId = ?", arguments: [id.description])
        try SyncLog.touch(db, .transfer, id)
    }

    static func restoreTransfer(_ db: Database, id: EntityID, actorId: EntityID) throws {
        guard var transfer = try Transfer.fetchOne(db, key: id.description), transfer.deletedAt != nil else { throw ExpenseStoreError.versionConflict }
        transfer.deletedAt = nil
        transfer.updatedAt = Date()
        transfer.updatedBy = actorId
        transfer.version += 1
        try transfer.update(db)
        try insertJournal(db, for: transfer)
        try SyncLog.touch(db, .transfer, id)
    }
}
