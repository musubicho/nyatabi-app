import Foundation
import GRDB
import LedgerDomain

public final class GroupStore: Sendable {
    let writer: any DatabaseWriter

    init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    public static func onDisk(at url: URL) throws -> GroupStore {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = try GroupStore(writer: try DatabaseQueue(path: url.path))
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        return store
    }

    public static func inMemory() throws -> GroupStore {
        try GroupStore(writer: try DatabaseQueue())
    }

    public func states() throws -> [GroupState] {
        try writer.read { db in try Row.fetchAll(db, sql: "SELECT * FROM groupState").map(Self.state) }
    }

    public func state(ledgerId: EntityID) throws -> GroupState? {
        try writer.read { db in try Self.state(db, ledgerId) }
    }

    public func apply(ledgerId: EntityID, prevSeq: Int64, messages: [GroupMessage]) throws -> GroupApply {
        try writer.write { db in
            var state = try Self.state(db, ledgerId) ?? GroupState(ledgerId: ledgerId)
            guard prevSeq <= state.cursor else { return .gap }
            let inserted = try Self.upsert(db, messages)
            state.cursor = max(state.cursor, messages.map(\.seq).max() ?? prevSeq)
            try Self.save(db, state)
            return .applied(inserted: inserted)
        }
    }

    public func reset(ledgerId: EntityID, lastSeq: Int64, messages: [GroupMessage], more: Bool) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM groupMessage WHERE ledgerId = ?", arguments: [ledgerId.rawValue])
            _ = try Self.upsert(db, messages)
            var state = try Self.state(db, ledgerId) ?? GroupState(ledgerId: ledgerId)
            state.cursor = lastSeq
            state.historyComplete = !more
            try Self.save(db, state)
        }
    }

    public func page(ledgerId: EntityID, messages: [GroupMessage], more: Bool) throws {
        try writer.write { db in
            _ = try Self.upsert(db, messages)
            var state = try Self.state(db, ledgerId) ?? GroupState(ledgerId: ledgerId)
            if !more { state.historyComplete = true }
            try Self.save(db, state)
        }
    }

    public func member(_ update: GroupMemberUpdate) throws {
        try writer.write { db in
            var state = try Self.state(db, update.ledgerId) ?? GroupState(ledgerId: update.ledgerId)
            state.readOrdinal = update.readOrdinal
            state.mutedUntil = update.mutedUntil
            state.unreadBase = update.unread
            state.unreadAsOf = update.asOfOrdinal
            try Self.save(db, state)
        }
    }

    @discardableResult
    public func markRead(ledgerId: EntityID, ordinal: Int64) throws -> Bool {
        try writer.write { db in
            var state = try Self.state(db, ledgerId) ?? GroupState(ledgerId: ledgerId)
            guard ordinal > state.readOrdinal else { return false }
            state.readOrdinal = ordinal
            state.unreadBase = 0
            state.unreadAsOf = ordinal
            try Self.save(db, state)
            return true
        }
    }

    public func setMuted(ledgerId: EntityID, until: Date?) throws {
        try writer.write { db in
            var state = try Self.state(db, ledgerId) ?? GroupState(ledgerId: ledgerId)
            state.mutedUntil = until
            try Self.save(db, state)
        }
    }

    public func unread(ledgerId: EntityID, me: GroupIdentity) throws -> Int64 {
        try writer.read { db in try Self.unread(db, ledgerId, me) }
    }

    public func messages(ledgerId: EntityID, before: Int64?, limit: Int) throws -> [GroupMessage] {
        try writer.read { db in try Self.messages(db, ledgerId, before: before, limit: limit) }
    }

    public func message(id: EntityID) throws -> GroupMessage? {
        try writer.read { db in try Row.fetchOne(db, sql: "SELECT * FROM groupMessage WHERE id = ?", arguments: [id.rawValue]).map(Self.message) }
    }

    public func photoMessages() throws -> [GroupMessage] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM groupMessage WHERE kind = 'image' AND deletedAt IS NULL").map(Self.message)
        }
    }

    public func enqueue(_ draft: GroupDraft) throws {
        try writer.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO groupDraft (id, ledgerId, body, mentions, replyTo, images, participantId, senderName, createdAt, state, error, kind, location)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [draft.id.rawValue, draft.ledgerId.rawValue, draft.body, Self.json(draft.mentions), draft.replyTo?.rawValue, Self.json(draft.images),
                                 draft.participantId, draft.senderName, Self.ms(draft.createdAt), draft.state.rawValue, draft.error,
                                 draft.kind.rawValue, draft.location.map(Self.json)])
        }
    }

    public func drafts(ledgerId: EntityID? = nil) throws -> [GroupDraft] {
        try writer.read { db in try Self.drafts(db, ledgerId) }
    }

    public func setDraft(_ id: EntityID, state: GroupDraft.State, error: String? = nil) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE groupDraft SET state = ?, error = ? WHERE id = ?", arguments: [state.rawValue, error, id.rawValue])
        }
    }

    public func removeDraft(_ id: EntityID) throws {
        try writer.write { db in try db.execute(sql: "DELETE FROM groupDraft WHERE id = ?", arguments: [id.rawValue]) }
    }

    public func oldestOrdinal(ledgerId: EntityID) throws -> Int64? {
        try writer.read { db in try Int64.fetchOne(db, sql: "SELECT MIN(ordinal) FROM groupMessage WHERE ledgerId = ?", arguments: [ledgerId.rawValue]) }
    }

    public func dropDrafts(ledgerId: EntityID) throws {
        try writer.write { db in try db.execute(sql: "DELETE FROM groupDraft WHERE ledgerId = ?", arguments: [ledgerId.rawValue]) }
    }

    public func forget(ledgerId: EntityID) throws {
        try writer.write { db in
            for table in ["groupMessage", "groupState", "groupDraft"] {
                try db.execute(sql: "DELETE FROM \(table) WHERE ledgerId = ?", arguments: [ledgerId.rawValue])
            }
        }
    }

    public func wipe() throws {
        try writer.write { db in
            for table in ["groupMessage", "groupState", "groupDraft"] { try db.execute(sql: "DELETE FROM \(table)") }
        }
    }

    public func timeline(ledgerId: EntityID, limit: Int, me: GroupIdentity) -> AsyncValueObservation<GroupTimeline> {
        ValueObservation.tracking { db in
            GroupTimeline(
                messages: try Self.messages(db, ledgerId, before: nil, limit: limit),
                drafts: try Self.drafts(db, ledgerId),
                state: try Self.state(db, ledgerId) ?? GroupState(ledgerId: ledgerId),
                unread: try Self.unread(db, ledgerId, me)
            )
        }
        .values(in: writer)
    }

    public func summaries(me: GroupIdentity) -> AsyncValueObservation<[EntityID: GroupSummary]> {
        ValueObservation.tracking { db in
            var result: [EntityID: GroupSummary] = [:]
            let rows = try Row.fetchAll(db, sql: """
                SELECT m.* FROM groupMessage m
                WHERE m.ordinal = (SELECT MAX(ordinal) FROM groupMessage WHERE ledgerId = m.ledgerId)
                """)
            for last in rows.map(Self.message) {
                result[last.ledgerId] = GroupSummary(last: last, unread: try Self.unread(db, last.ledgerId, me))
            }
            return result
        }
        .values(in: writer)
    }

    public func liveLocations(sentFrom deviceId: EntityID) -> AsyncValueObservation<[GroupMessage]> {
        ValueObservation.tracking { db in
            try Row.fetchAll(db, sql: "SELECT * FROM groupMessage WHERE kind = ? AND senderDeviceId = ? ORDER BY ordinal",
                             arguments: [GroupMessage.Kind.liveLocation.rawValue, deviceId.rawValue]).map(Self.message)
        }
        .removeDuplicates()
        .values(in: writer)
    }

    public func liveLocations(ledgerId: EntityID) -> AsyncValueObservation<[GroupMessage]> {
        ValueObservation.tracking { db in
            try Row.fetchAll(db, sql: "SELECT * FROM groupMessage WHERE kind = ? AND ledgerId = ? AND deletedAt IS NULL ORDER BY ordinal",
                             arguments: [GroupMessage.Kind.liveLocation.rawValue, ledgerId.rawValue]).map(Self.message)
        }
        .removeDuplicates()
        .values(in: writer)
    }
}

public struct GroupTimeline: Hashable, Sendable {
    public var messages: [GroupMessage]
    public var drafts: [GroupDraft]
    public var state: GroupState
    public var unread: Int64
}

public struct GroupSummary: Hashable, Sendable {
    public var last: GroupMessage
    public var unread: Int64
}

extension GroupStore {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("group-v1") { db in
            try db.execute(sql: """
                CREATE TABLE groupMessage (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL, ordinal INTEGER NOT NULL, seq INTEGER NOT NULL,
                  senderUserId TEXT, senderDeviceId INTEGER NOT NULL, senderParticipantId TEXT NOT NULL, senderName TEXT NOT NULL, kind TEXT NOT NULL,
                  body TEXT NOT NULL, mentions TEXT NOT NULL, replyTo INTEGER, images TEXT NOT NULL, reactions TEXT NOT NULL,
                  createdAt INTEGER NOT NULL, editedAt INTEGER, deletedAt INTEGER);
                CREATE INDEX groupMessage_on_ledgerId_ordinal ON groupMessage(ledgerId, ordinal);
                CREATE TABLE groupState (ledgerId INTEGER PRIMARY KEY NOT NULL, cursor INTEGER NOT NULL, readOrdinal INTEGER NOT NULL, unreadBase INTEGER NOT NULL,
                  unreadAsOf INTEGER NOT NULL, mutedUntil INTEGER, historyComplete INTEGER NOT NULL);
                CREATE TABLE groupDraft (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL, body TEXT NOT NULL, mentions TEXT NOT NULL, replyTo INTEGER,
                  images TEXT NOT NULL, participantId TEXT NOT NULL, senderName TEXT NOT NULL, createdAt INTEGER NOT NULL, state TEXT NOT NULL, error TEXT);
                """)
        }
        migrator.registerMigration("group-v2") { db in
            try db.execute(sql: """
                ALTER TABLE groupMessage ADD COLUMN location TEXT;
                ALTER TABLE groupDraft ADD COLUMN kind TEXT NOT NULL DEFAULT 'text';
                ALTER TABLE groupDraft ADD COLUMN location TEXT;
                """)
        }
        migrator.registerMigration("group-v3") { db in
            try db.execute(sql: """
                ALTER TABLE groupMessage ADD COLUMN agent TEXT;
                ALTER TABLE groupMessage ADD COLUMN card TEXT;
                ALTER TABLE groupMessage ADD COLUMN cardState TEXT;
                ALTER TABLE groupMessage ADD COLUMN resolvedBy TEXT;
                """)
        }
        migrator.registerMigration("group-v4") { db in
            try db.execute(sql: "ALTER TABLE groupMessage ADD COLUMN poll TEXT")
        }
        migrator.registerMigration("group-v5") { db in
            try db.execute(sql: "ALTER TABLE groupMessage ADD COLUMN weather TEXT")
        }
        return migrator
    }

    static func upsert(_ db: Database, _ messages: [GroupMessage]) throws -> [GroupMessage] {
        var inserted: [GroupMessage] = []
        for message in messages {
            try db.execute(sql: "DELETE FROM groupDraft WHERE id = ?", arguments: [message.id.rawValue])
            let stored = try Int64.fetchOne(db, sql: "SELECT seq FROM groupMessage WHERE id = ?", arguments: [message.id.rawValue])
            if let stored, stored >= message.seq { continue }
            if stored == nil { inserted.append(message) }
            try db.execute(sql: """
                INSERT OR REPLACE INTO groupMessage (id, ledgerId, ordinal, seq, senderUserId, senderDeviceId, senderParticipantId, senderName, kind, body,
                  mentions, replyTo, images, reactions, createdAt, editedAt, deletedAt, location, agent, card, cardState, resolvedBy, poll, weather)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [message.id.rawValue, message.ledgerId.rawValue, message.ordinal, message.seq, message.senderUserId, message.senderDeviceId.rawValue,
                                 message.senderParticipantId, message.senderName, message.kind.rawValue, message.body, json(message.mentions),
                                 message.replyTo?.rawValue, json(message.images), json(message.reactions), ms(message.createdAt),
                                 message.editedAt.map(ms), message.deletedAt.map(ms), message.location.map(json), message.agent.map(json),
                                 message.card.map(json), message.cardState?.rawValue, message.resolvedBy, message.poll.map(json),
                                 message.weather.map(json)])
        }
        return inserted
    }

    static func state(_ db: Database, _ ledgerId: EntityID) throws -> GroupState? {
        try Row.fetchOne(db, sql: "SELECT * FROM groupState WHERE ledgerId = ?", arguments: [ledgerId.rawValue]).map(state)
    }

    static func save(_ db: Database, _ state: GroupState) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO groupState (ledgerId, cursor, readOrdinal, unreadBase, unreadAsOf, mutedUntil, historyComplete) VALUES (?, ?, ?, ?, ?, ?, ?)
            """, arguments: [state.ledgerId.rawValue, state.cursor, state.readOrdinal, state.unreadBase, state.unreadAsOf, state.mutedUntil.map(ms), state.historyComplete])
    }

    static func unread(_ db: Database, _ ledgerId: EntityID, _ me: GroupIdentity) throws -> Int64 {
        let state = try state(db, ledgerId) ?? GroupState(ledgerId: ledgerId)
        let newer = try Int64.fetchOne(db, sql: """
            SELECT COUNT(*) FROM groupMessage WHERE ledgerId = ? AND ordinal > ? AND deletedAt IS NULL AND senderDeviceId <> ?
              AND (senderUserId IS NULL OR ? IS NULL OR senderUserId <> ?)
            """, arguments: [ledgerId.rawValue, max(state.unreadAsOf, state.readOrdinal), me.deviceId.rawValue, me.userId, me.userId]) ?? 0
        return state.unreadBase + newer
    }

    static func messages(_ db: Database, _ ledgerId: EntityID, before: Int64?, limit: Int) throws -> [GroupMessage] {
        try Row.fetchAll(db, sql: "SELECT * FROM groupMessage WHERE ledgerId = ? AND ordinal < ? ORDER BY ordinal DESC LIMIT ?",
                         arguments: [ledgerId.rawValue, before ?? Int64.max, limit]).map(message).reversed()
    }

    static func drafts(_ db: Database, _ ledgerId: EntityID?) throws -> [GroupDraft] {
        let rows = if let ledgerId {
            try Row.fetchAll(db, sql: "SELECT * FROM groupDraft WHERE ledgerId = ? ORDER BY createdAt, id", arguments: [ledgerId.rawValue])
        } else {
            try Row.fetchAll(db, sql: "SELECT * FROM groupDraft ORDER BY createdAt, id")
        }
        return rows.map { row in
            GroupDraft(id: EntityID(rawValue: row["id"]), ledgerId: EntityID(rawValue: row["ledgerId"]), body: row["body"], mentions: decode(row["mentions"]) ?? [],
                       replyTo: (row["replyTo"] as Int64?).map(EntityID.init(rawValue:)), images: decode(row["images"]) ?? [], participantId: row["participantId"],
                       senderName: row["senderName"], createdAt: date(row["createdAt"]), state: GroupDraft.State(rawValue: row["state"]) ?? .queued, error: row["error"],
                       kind: GroupMessage.Kind(rawValue: row["kind"]) ?? .text, location: (row["location"] as String?).flatMap { decode($0) })
        }
    }

    static func state(_ row: Row) -> GroupState {
        GroupState(ledgerId: EntityID(rawValue: row["ledgerId"]), cursor: row["cursor"], readOrdinal: row["readOrdinal"], unreadBase: row["unreadBase"],
                   unreadAsOf: row["unreadAsOf"], mutedUntil: (row["mutedUntil"] as Int64?).map(date), historyComplete: row["historyComplete"])
    }

    static func message(_ row: Row) -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: row["id"]), ledgerId: EntityID(rawValue: row["ledgerId"]), ordinal: row["ordinal"], seq: row["seq"],
                     senderUserId: row["senderUserId"], senderDeviceId: EntityID(rawValue: row["senderDeviceId"]), senderParticipantId: row["senderParticipantId"],
                     senderName: row["senderName"], kind: GroupMessage.Kind(rawValue: row["kind"]) ?? .text, body: row["body"], mentions: decode(row["mentions"]) ?? [],
                     replyTo: (row["replyTo"] as Int64?).map(EntityID.init(rawValue:)), images: decode(row["images"]) ?? [], reactions: decode(row["reactions"]) ?? [:],
                     createdAt: date(row["createdAt"]), editedAt: (row["editedAt"] as Int64?).map(date), deletedAt: (row["deletedAt"] as Int64?).map(date),
                     location: (row["location"] as String?).flatMap { decode($0) }, agent: (row["agent"] as String?).flatMap { decode($0) },
                     card: (row["card"] as String?).flatMap { decode($0) }, cardState: (row["cardState"] as String?).flatMap(GroupCardState.init(rawValue:)),
                     resolvedBy: row["resolvedBy"], poll: (row["poll"] as String?).flatMap { decode($0) },
                     weather: (row["weather"] as String?).flatMap { decode($0) })
    }

    static func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    static func json<T: Encodable>(_ value: T) -> String {
        String(decoding: (try? JSONEncoder().encode(value)) ?? Data("null".utf8), as: UTF8.self)
    }

    static func decode<T: Decodable>(_ text: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(text.utf8))
    }
}
