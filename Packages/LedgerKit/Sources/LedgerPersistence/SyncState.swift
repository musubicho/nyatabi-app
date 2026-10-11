import Foundation
import GRDB
import LedgerDomain

public enum SyncLedgerState: String, Hashable, Sendable, Codable {
    case active, removed, discarded
}

public enum SyncLedgerRole: String, Hashable, Sendable, Codable {
    case owner, member
}

public struct SyncLedger: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "syncLedger"
    public var ledgerId: EntityID
    public var cursor: Int64
    public var state: SyncLedgerState
    public var sharedAt: Date
    public var generation: String?
    public var shared = false
    public var role: SyncLedgerRole = .owner
}

public enum SyncWriteError: Error, Equatable, Sendable, LocalizedError {
    case ledgerReadOnly
    case notOwner

    public var errorDescription: String? {
        switch self {
        case .ledgerReadOnly: String(localized: "You're no longer a member and can only view", bundle: .module)
        case .notOwner: String(localized: "Only the ledger owner can change this", bundle: .module)
        }
    }
}

public struct OverwrittenExpense: Hashable, Sendable {
    public var editorName: String?
    public var mine: SyncAction
}

extension LedgerStore {
    public static func isLedgerReadOnly(_ db: Database, ledgerId: EntityID) throws -> Bool {
        let completed = try Ledger.fetchOne(db, key: ledgerId)?.archivedAt != nil
        let membershipReadOnly = try isLedgerMembershipReadOnly(db, ledgerId: ledgerId)
        return completed || membershipReadOnly
    }

    public static func isLedgerMembershipReadOnly(_ db: Database, ledgerId: EntityID) throws -> Bool {
        guard let state = try SyncLedger.fetchOne(db, key: ledgerId)?.state else { return false }
        return state != .active
    }

    public static func isOwner(_ db: Database, ledgerId: EntityID) throws -> Bool {
        try SyncLedger.fetchOne(db, key: ledgerId)?.role != .member
    }

    public func isOwner(ledgerId: EntityID) throws -> Bool {
        try writer.read { try Self.isOwner($0, ledgerId: ledgerId) }
    }

    public func setRole(ledgerId: EntityID, _ role: SyncLedgerRole) throws {
        try writer.write { try $0.execute(sql: "UPDATE syncLedger SET role = ? WHERE ledgerId = ?", arguments: [role.rawValue, ledgerId.description]) }
    }

    public func syncLedgers() throws -> [SyncLedger] {
        try writer.read { try SyncLedger.order(Column("sharedAt")).fetchAll($0) }
    }

    public func observeSyncLedger(ledgerId: EntityID) -> ValueObservation<ValueReducers.Fetch<SyncLedger?>> {
        ValueObservation.tracking { try SyncLedger.fetchOne($0, key: ledgerId) }
    }

    public func markShared(ledgerId: EntityID) throws {
        try writer.write { db in
            let previous = try SyncLedger.fetchOne(db, key: ledgerId.description)?.state
            try db.execute(sql: """
                INSERT INTO syncLedger (ledgerId, cursor, state, sharedAt) VALUES (?, 0, 'active', ?)
                ON CONFLICT(ledgerId) DO UPDATE SET state = 'active'
                """, arguments: [ledgerId.description, Date()])
            guard previous == .discarded,
                  let latest = try SyncAction.filter(Column("entity") == SyncEntity.ledger.rawValue && Column("entityId") == ledgerId.description)
                    .filter(sql: SyncLog.notRefused).order(Column("id").desc).fetchOne(db) else { return }
            try SyncLog.restore(db, latest)
        }
    }

    public func markGroupShared(ledgerId: EntityID) throws {
        try writer.write {
            try $0.execute(sql: "UPDATE syncLedger SET shared = 1 WHERE ledgerId = ? AND shared = 0 AND state = 'active'", arguments: [ledgerId.description])
        }
    }

    public func setSyncState(ledgerId: EntityID, _ state: SyncLedgerState) throws {
        try writer.write { try $0.execute(sql: "UPDATE syncLedger SET state = ? WHERE ledgerId = ?", arguments: [state.rawValue, ledgerId.description]) }
    }

    /// Only reset replica bookkeeping. The local rows and original action ordering remain authoritative.
    public func prepareSync(ledgerId: EntityID, generation: String, shared: Bool, restart: Bool = false) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE syncLedger SET shared = ? WHERE ledgerId = ?", arguments: [shared, ledgerId.description])
            guard let ledger = try SyncLedger.fetchOne(db, key: ledgerId.description), restart || ledger.generation != generation else { return }
            try db.execute(sql: "UPDATE syncLedger SET generation = ?, cursor = 0 WHERE ledgerId = ?",
                           arguments: [generation, ledgerId.description])
            try Self.requeueLatest(db, ledgerIds: [ledgerId.description])
        }
    }

    public func advanceCursor(ledgerId: EntityID, to seq: Int64) throws {
        try writer.write { try $0.execute(sql: "UPDATE syncLedger SET cursor = MAX(cursor, ?) WHERE ledgerId = ?", arguments: [seq, ledgerId.description]) }
    }

    public func pendingActions(ledgerId: EntityID, limit: Int) throws -> [SyncAction] {
        try writer.read { db in
            try SyncAction.fetchAll(db, sql: """
                SELECT action.* FROM action WHERE action.ledgerId = ? AND action.serverSeq IS NULL AND \(Self.newestPending)
                ORDER BY action.id LIMIT ?
                """, arguments: [ledgerId.description, limit])
        }
    }

    public func pendingUploads(limit: Int) throws -> [SyncAction] {
        try writer.read { db in
            try SyncAction.fetchAll(db, sql: """
                SELECT action.* FROM action JOIN syncLedger ON syncLedger.ledgerId = action.ledgerId
                WHERE action.serverSeq IS NULL AND syncLedger.state = 'active' AND \(Self.newestPending) ORDER BY action.id LIMIT ?
                """, arguments: [limit])
        }
    }

    public func observePendingUploads() -> ValueObservation<ValueReducers.Fetch<Int>> {
        ValueObservation.tracking { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM action JOIN syncLedger ON syncLedger.ledgerId = action.ledgerId
                WHERE action.serverSeq IS NULL AND syncLedger.state = 'active' AND \(Self.newestPending)
                """) ?? 0
        }
    }

    static let newestPending = "action.id = (SELECT MAX(b.id) FROM action b WHERE b.entity = action.entity AND b.entityId = action.entityId AND b.serverSeq IS NULL)"

    public func markUploaded(_ accepted: [(id: String, seq: Int64)]) throws {
        try writer.write { db in
            for (id, seq) in accepted {
                try db.execute(sql: "UPDATE action SET serverSeq = ? WHERE id = ?", arguments: [seq, id])
                try db.execute(sql: """
                    UPDATE action SET serverSeq = 0
                    WHERE serverSeq IS NULL AND id < ? AND (entity, entityId) = (SELECT entity, entityId FROM action WHERE id = ?)
                    """, arguments: [id, id])
            }
        }
    }

    static func requeueLatest(_ db: Database, ledgerIds: [String]?) throws {
        let scope = ledgerIds.map { ids in "ledgerId IN (\(ids.map { _ in "?" }.joined(separator: ",")))" } ?? "1"
        try db.execute(sql: """
            UPDATE action SET serverSeq = CASE WHEN id = (
                SELECT MAX(b.id) FROM action b WHERE b.entity = action.entity AND b.entityId = action.entityId AND (b.serverSeq IS NULL OR b.serverSeq >= 0)
            ) THEN NULL ELSE 0 END
            WHERE serverSeq > 0 AND \(scope)
            """, arguments: StatementArguments(ledgerIds ?? []))
    }

    public func markRejected(_ id: String) throws {
        try writer.write { try $0.execute(sql: "UPDATE action SET serverSeq = -1 WHERE id = ?", arguments: [id]) }
    }

    @discardableResult
    public func rollBackRefused(_ ids: [String]) throws -> Int {
        try writer.write { db in
            var count = 0
            for id in ids {
                guard let refused = try SyncAction.fetchOne(db, key: id) else { continue }
                try db.execute(sql: "UPDATE action SET serverSeq = -1 WHERE id = ?", arguments: [id])
                count += 1
                let kept = try SyncAction.fetchOne(db, sql: """
                    SELECT * FROM action WHERE entity = ? AND entityId = ? AND \(SyncLog.notRefused) ORDER BY id DESC LIMIT 1
                    """, arguments: [refused.entity.rawValue, refused.entityId.description])
                if let kept { try SyncLog.restore(db, kept) } else { try SyncLog.retire(db, refused.entity, refused.entityId) }
            }
            return count
        }
    }

    public func rejectedActionCount() throws -> Int {
        try writer.read { try SyncAction.filter(Column("serverSeq") == -1).fetchCount($0) }
    }

    public func discardLocalCopy(ledgerId: EntityID) throws {
        try writer.write { db in
            guard try SyncLedger.fetchOne(db, key: ledgerId.description)?.state == .removed else { return }
            try db.execute(sql: "UPDATE syncLedger SET state = 'discarded' WHERE ledgerId = ?", arguments: [ledgerId.description])
            try db.execute(sql: "UPDATE ledger SET deletedAt = ? WHERE id = ?", arguments: [Date(), ledgerId.description])
        }
    }

    public func hasClaimed(ledgerId: EntityID) throws -> Bool {
        try writer.read { db in
            try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == actorId.description && Column("deletedAt") == nil).fetchCount(db) > 0
        }
    }

    public func unclaimedParticipants(ledgerId: EntityID) throws -> [Participant] {
        try writer.read { db in
            try Participant.fetchAll(db, sql: """
                SELECT p.* FROM participant p
                WHERE p.ledgerId = ? AND p.deletedAt IS NULL
                AND NOT EXISTS (SELECT 1 FROM member m WHERE m.participantId = p.id AND m.deletedAt IS NULL)
                ORDER BY p.createdAt, p.name
                """, arguments: [ledgerId.description])
        }
    }

    public func claim(ledgerId: EntityID, participantId: EntityID) throws {
        try syncWrite { db in
            try Self.insertMember(db, ledgerId: ledgerId, participantId: participantId, actorId: actorId)
            if let name = try Participant.fetchOne(db, key: participantId.description)?.name {
                try Self.adoptProfileName(db, name, actorId: actorId)
            }
            guard let avatar = try Self.profileAvatar(db, actorId: actorId) else { return }
            try Self.stampAvatar(db, participantId, avatar, actorId: actorId)
        }
    }

    @discardableResult
    public func claimAsNew(ledgerId: EntityID, name: String) throws -> Participant {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        return try syncWrite { db in
            let now = Date()
            let participant = Participant(id: EntityID(), ledgerId: ledgerId, name: name, avatar: try Self.profileAvatar(db, actorId: actorId), createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
            try participant.insert(db)
            try SyncLog.touch(db, .participant, participant.id)
            try Self.insertMember(db, ledgerId: ledgerId, participantId: participant.id, actorId: actorId)
            try Self.adoptProfileName(db, name, actorId: actorId)
            return participant
        }
    }

    public func unsharedLedgerIds() throws -> [EntityID] {
        try writer.read { db in
            try EntityID.fetchAll(db, sql: "SELECT id FROM ledger WHERE deletedAt IS NULL AND id NOT IN (SELECT ledgerId FROM syncLedger) ORDER BY createdAt, id")
        }
    }

    public func autoClaim(ledgerId: EntityID, deviceIds: [EntityID]) throws {
        try syncWrite { db in
            guard try !Self.isLedgerReadOnly(db, ledgerId: ledgerId) else { return }
            let live = Member.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
            guard try live.filter(Column("actorId") == actorId.description).fetchCount(db) == 0,
                  let sibling = try live.filter(deviceIds.map(\.description).contains(Column("actorId"))).order(Column("createdAt")).fetchOne(db) else { return }
            try Self.insertMember(db, ledgerId: ledgerId, participantId: sibling.participantId, actorId: actorId)
            if let name = try Participant.fetchOne(db, key: sibling.participantId.description)?.name {
                try Self.adoptProfileName(db, name, actorId: actorId)
            }
        }
    }

    public func detachAccount(soloLedgerIds: [EntityID]) throws {
        let solo = soloLedgerIds.map(\.description)
        try writer.write { db in
            try SyncLedger.filter(solo.contains(Column("ledgerId"))).deleteAll(db)
            // The server deleted these ledgers, so a later re-share must upload every entity again.
            try Self.requeueLatest(db, ledgerIds: solo)
        }
    }

    private static func insertMember(_ db: Database, ledgerId: EntityID, participantId: EntityID, actorId: EntityID) throws {
        let now = Date()
        let member = Member(id: EntityID(), ledgerId: ledgerId, participantId: participantId, actorId: actorId, role: .editor,
                            createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        try member.insert(db)
        try SyncLog.touch(db, .member, member.id)
    }

    public func overwrittenExpense(id: EntityID) throws -> OverwrittenExpense? {
        try writer.read { db in
            let latest = SyncAction.filter(Column("entity") == SyncEntity.expense.rawValue && Column("entityId") == id.description)
                .filter(sql: SyncLog.notRefused).order(Column("id").desc)
            guard let winner = try latest.fetchOne(db), winner.actorId != actorId,
                  let mine = try latest.filter(Column("actorId") == actorId.description).fetchOne(db) else { return nil }
            let editor = try String.fetchOne(db, sql: """
                SELECT p.name FROM member m JOIN participant p ON p.id = m.participantId
                WHERE m.ledgerId = ? AND m.actorId = ? AND m.deletedAt IS NULL
                """, arguments: [winner.ledgerId.description, winner.actorId.description])
            return OverwrittenExpense(editorName: editor, mine: mine)
        }
    }

    public func restoreMyVersion(expenseId: EntityID) throws {
        guard let overwritten = try overwrittenExpense(id: expenseId) else { return }
        try syncWrite { db in
            let current = try Expense.fetchOne(db, key: expenseId.description)?.version ?? 0
            try SyncLog.restore(db, overwritten.mine)
            try db.execute(sql: "UPDATE expense SET version = ?, updatedAt = ?, updatedBy = ? WHERE id = ?",
                           arguments: [current + 1, Date(), actorId.description, expenseId.description])
            try SyncLog.touch(db, .expense, expenseId)
        }
    }
}
