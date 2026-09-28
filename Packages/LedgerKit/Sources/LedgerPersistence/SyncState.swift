import Foundation
import GRDB
import LedgerDomain

public enum SyncLedgerState: String, Hashable, Sendable, Codable {
    case active, removed, discarded
}

public struct SyncLedger: Hashable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "syncLedger"
    public var ledgerId: UUID
    public var cursor: Int64
    public var state: SyncLedgerState
    public var sharedAt: Date

    public static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy { .uppercaseString }
}

public enum SyncWriteError: Error, Equatable, Sendable, LocalizedError {
    case ledgerReadOnly

    public var errorDescription: String? { "这个账本已停止共享，只能查看" }
}

public struct OverwrittenExpense: Hashable, Sendable {
    public var editorName: String?
    public var mine: SyncAction
}

extension LedgerStore {
    public func syncLedgers() throws -> [SyncLedger] {
        try writer.read { try SyncLedger.order(Column("sharedAt")).fetchAll($0) }
    }

    public func observeSyncLedger(ledgerId: UUID) -> ValueObservation<ValueReducers.Fetch<SyncLedger?>> {
        ValueObservation.tracking { try SyncLedger.fetchOne($0, key: ledgerId.uuidString) }
    }

    public func markShared(ledgerId: UUID) throws {
        try writer.write { db in
            let previous = try SyncLedger.fetchOne(db, key: ledgerId.uuidString)?.state
            try db.execute(sql: """
                INSERT INTO syncLedger (ledgerId, cursor, state, sharedAt) VALUES (?, 0, 'active', ?)
                ON CONFLICT(ledgerId) DO UPDATE SET state = 'active'
                """, arguments: [ledgerId.uuidString, Date()])
            guard previous == .discarded,
                  let latest = try SyncAction.filter(Column("entity") == SyncEntity.ledger.rawValue && Column("entityId") == ledgerId.uuidString)
                    .order(Column("id").desc).fetchOne(db) else { return }
            try SyncLog.restore(db, latest)
        }
    }

    public func setSyncState(ledgerId: UUID, _ state: SyncLedgerState) throws {
        try writer.write { try $0.execute(sql: "UPDATE syncLedger SET state = ? WHERE ledgerId = ?", arguments: [state.rawValue, ledgerId.uuidString]) }
    }

    public func advanceCursor(ledgerId: UUID, to seq: Int64) throws {
        try writer.write { try $0.execute(sql: "UPDATE syncLedger SET cursor = MAX(cursor, ?) WHERE ledgerId = ?", arguments: [seq, ledgerId.uuidString]) }
    }

    public func pendingActions(ledgerId: UUID, limit: Int) throws -> [SyncAction] {
        try writer.read { db in
            try SyncAction.filter(Column("ledgerId") == ledgerId.uuidString && Column("serverSeq") == nil).order(Column("id")).limit(limit).fetchAll(db)
        }
    }

    public func observePendingCount() -> ValueObservation<ValueReducers.Fetch<Int>> {
        ValueObservation.tracking { try SyncAction.filter(Column("serverSeq") == nil).fetchCount($0) }
    }

    public func markUploaded(_ accepted: [(id: String, seq: Int64)]) throws {
        try writer.write { db in
            for (id, seq) in accepted { try db.execute(sql: "UPDATE action SET serverSeq = ? WHERE id = ?", arguments: [seq, id]) }
        }
    }

    public func markRejected(_ id: String) throws {
        try writer.write { try $0.execute(sql: "UPDATE action SET serverSeq = -1 WHERE id = ?", arguments: [id]) }
    }

    public func rejectedActionCount() throws -> Int {
        try writer.read { try SyncAction.filter(Column("serverSeq") == -1).fetchCount($0) }
    }

    public func discardLocalCopy(ledgerId: UUID) throws {
        try writer.write { db in
            guard try SyncLedger.fetchOne(db, key: ledgerId.uuidString)?.state == .removed else { return }
            try db.execute(sql: "UPDATE syncLedger SET state = 'discarded' WHERE ledgerId = ?", arguments: [ledgerId.uuidString])
            try db.execute(sql: "UPDATE ledger SET deletedAt = ? WHERE id = ?", arguments: [Date(), ledgerId.uuidString])
        }
    }

    public func hasClaimed(ledgerId: UUID) throws -> Bool {
        try writer.read { db in
            try Member.filter(Column("ledgerId") == ledgerId.uuidString && Column("actorId") == actorId.uuidString && Column("deletedAt") == nil).fetchCount(db) > 0
        }
    }

    public func unclaimedParticipants(ledgerId: UUID) throws -> [Participant] {
        try writer.read { db in
            try Participant.fetchAll(db, sql: """
                SELECT p.* FROM participant p
                WHERE p.ledgerId = ? AND p.deletedAt IS NULL
                AND NOT EXISTS (SELECT 1 FROM member m WHERE m.participantId = p.id AND m.deletedAt IS NULL)
                ORDER BY p.createdAt, p.name
                """, arguments: [ledgerId.uuidString])
        }
    }

    public func claim(ledgerId: UUID, participantId: UUID) throws {
        try syncWrite { db in try Self.insertMember(db, ledgerId: ledgerId, participantId: participantId, actorId: actorId) }
    }

    @discardableResult
    public func claimAsNew(ledgerId: UUID, name: String) throws -> Participant {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        return try syncWrite { db in
            let now = Date()
            let participant = Participant(id: UUID(), ledgerId: ledgerId, name: name, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
            try participant.insert(db)
            try SyncLog.touch(db, .participant, participant.id)
            try Self.insertMember(db, ledgerId: ledgerId, participantId: participant.id, actorId: actorId)
            return participant
        }
    }

    private static func insertMember(_ db: Database, ledgerId: UUID, participantId: UUID, actorId: UUID) throws {
        let now = Date()
        let member = Member(id: UUID(), ledgerId: ledgerId, participantId: participantId, actorId: actorId, role: .editor,
                            createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        try member.insert(db)
        try SyncLog.touch(db, .member, member.id)
    }

    public func overwrittenExpense(id: UUID) throws -> OverwrittenExpense? {
        try writer.read { db in
            let latest = SyncAction.filter(Column("entity") == SyncEntity.expense.rawValue && Column("entityId") == id.uuidString).order(Column("id").desc)
            guard let winner = try latest.fetchOne(db), winner.actorId != actorId,
                  let mine = try latest.filter(Column("actorId") == actorId.uuidString).fetchOne(db) else { return nil }
            let editor = try String.fetchOne(db, sql: """
                SELECT p.name FROM member m JOIN participant p ON p.id = m.participantId
                WHERE m.ledgerId = ? AND m.actorId = ? AND m.deletedAt IS NULL
                """, arguments: [winner.ledgerId.uuidString, winner.actorId.uuidString])
            return OverwrittenExpense(editorName: editor, mine: mine)
        }
    }

    public func restoreMyVersion(expenseId: UUID) throws {
        guard let overwritten = try overwrittenExpense(id: expenseId) else { return }
        try syncWrite { db in
            let current = try Expense.fetchOne(db, key: expenseId.uuidString)?.version ?? 0
            try SyncLog.restore(db, overwritten.mine)
            try db.execute(sql: "UPDATE expense SET version = ?, updatedAt = ?, updatedBy = ? WHERE id = ?",
                           arguments: [current + 1, Date(), actorId.uuidString, expenseId.uuidString])
            try SyncLog.touch(db, .expense, expenseId)
        }
    }
}
