import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    // A signed-out restore makes this install a new author. Signed out, every earlier author of this data was the same
    // person on a previous install, so where exactly one of them was a ledger's member, this install becomes that member.
    // Shared ledgers are left to account recovery. Returns the local ledgers where "me" stays unclear.
    public func adoptBackupAuthorship() throws -> [EntityID] {
        try writer.write { db in
            let ledgers = try EntityID.fetchAll(db, sql: """
                SELECT id FROM ledger WHERE deletedAt IS NULL AND id NOT IN (SELECT ledgerId FROM syncLedger)
                  AND id NOT IN (SELECT ledgerId FROM member WHERE actorId = ? AND deletedAt IS NULL)
                ORDER BY createdAt, id
                """, arguments: [actorId.description])
            var unclear: [EntityID] = []
            for ledger in ledgers {
                let participants = try EntityID.fetchAll(db, sql: """
                    SELECT DISTINCT m.participantId FROM member m JOIN participant p ON p.id = m.participantId
                    WHERE m.ledgerId = ? AND m.deletedAt IS NULL AND p.deletedAt IS NULL
                      AND (m.actorId IN (SELECT actorId FROM billingActor) OR m.actorId IN (SELECT actorId FROM backupRecovery))
                    """, arguments: [ledger.description])
                guard participants.count == 1 else { unclear.append(ledger); continue }
                try Self.insertMember(db, ledgerId: ledger, participantId: participants[0], actorId: actorId)
            }
            // Restoring who I am is not an edit, so a completed ledger accepts it too.
            try SyncLog.flush(db, actorId: actorId, now: clock(), enforceReadOnly: false)
            return unclear
        }
    }
}
