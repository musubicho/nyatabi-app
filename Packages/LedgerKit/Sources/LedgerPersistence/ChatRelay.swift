import Foundation
import GRDB
import LedgerDomain

public struct ChatImage: Sendable, Hashable {
    public let id: EntityID
    public let sha256: String
    public let mimeType: String
    public let thumbnail: Bool

    init(id: EntityID, sha256: String, mimeType: String, thumbnail: Bool = false) {
        self.id = id
        self.sha256 = sha256
        self.mimeType = mimeType
        self.thumbnail = thumbnail
    }
}

public struct ChatTurnUpload: Sendable {
    public let conversation: String
    public let turnId: EntityID
    public let version: Int
    public let payload: Data
    public let images: [ChatImage]
}

public struct ChatIncoming: Sendable {
    public let seq: Int64
    public let conversation: String
    public let turnId: EntityID
    public let deviceId: EntityID
    public let payload: Data

    public init(seq: Int64, conversation: String, turnId: EntityID, deviceId: EntityID, payload: Data) {
        self.seq = seq
        self.conversation = conversation
        self.turnId = turnId
        self.deviceId = deviceId
        self.payload = payload
    }
}

enum ChatRelayRows {
    static let tables = ["message", "agentRun", "agentTranscript", "agentToolExecution", "messageImage"]
    // A card may arrive before the ledger sync brings the expense it recorded; after this long it shows without the link.
    static let referenceWait: TimeInterval = 10 * 60

    static func encode(_ row: Row) -> [String: Any] {
        var object: [String: Any] = [:]
        for (column, value) in row where column != "conversationId" {
            switch value.storage {
            case .int64(let number): object[column] = String(number)
            case .double(let number): object[column] = number
            case .string(let text): object[column] = text
            case .null, .blob: object[column] = NSNull()
            }
        }
        return object
    }

    static func value(_ any: Any?) -> DatabaseValue {
        switch any {
        case let text as String: text.databaseValue
        case let number as NSNumber: CFGetTypeID(number) == CFBooleanGetTypeID() ? number.boolValue.databaseValue : number.doubleValue.databaseValue
        default: .null
        }
    }

    static func insert(_ db: Database, _ table: String, _ rows: [[String: Any]], conversationId: EntityID?, upsertKey: String? = nil) throws {
        let known = Set(try db.columns(in: table).map(\.name))
        for row in rows {
            var values = row.filter { known.contains($0.key) && $0.key != "conversationId" }.mapValues { value($0) }
            if let conversationId { values["conversationId"] = conversationId.databaseValue }
            let columns = values.keys.sorted()
            let quoted = columns.map { "\"\($0)\"" }.joined(separator: ", ")
            var sql = "INSERT INTO \(table) (\(quoted)) VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))"
            if let upsertKey {
                sql += " ON CONFLICT(\(upsertKey)) DO UPDATE SET " + columns.filter { $0 != upsertKey }.map { "\"\($0)\" = excluded.\"\($0)\"" }.joined(separator: ", ")
            }
            try db.execute(sql: sql, arguments: StatementArguments(columns.compactMap { values[$0] }))
        }
    }
}

private enum ChatApply { case applied, waiting, rejected }

extension LedgerStore {
    public func markChatTurn(messageId: EntityID) throws {
        try writer.write { try $0.execute(sql: "INSERT OR IGNORE INTO chatTurn (messageId) VALUES (?)", arguments: [messageId.description]) }
    }

    public func chatConversationKey(conversationId: EntityID) throws -> String? {
        try writer.read { db in try Conversation.fetchOne(db, key: conversationId.description).map(Self.chatKey) }
    }

    static func chatKey(_ conversation: Conversation) -> String {
        conversation.scope == .home ? "home" : conversation.ledgerId?.description ?? ""
    }

    public func chatUploads(limit: Int = 20) throws -> [ChatTurnUpload] {
        let directory = attachmentDirectory
        return try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT messageId, version FROM chatTurn t
                WHERE t.version > t.uploaded AND NOT EXISTS (SELECT 1 FROM agentRun r WHERE r.userMessageId = t.messageId AND r.status = 'running')
                ORDER BY t.messageId LIMIT ?
                """, arguments: [limit]).compactMap { try Self.chatTurnUpload(db, directory, turnId: $0["messageId"], version: $0["version"]) }
        }
    }

    public func chatHistoryUploads(after: EntityID?, limit: Int) throws -> [ChatTurnUpload] {
        let directory = attachmentDirectory
        return try writer.read { db in
            try EntityID.fetchAll(db, sql: """
                SELECT m.id FROM message m JOIN chatTurn t ON t.messageId = m.id WHERE m.role = 'user' AND m.id > ?
                  AND EXISTS (SELECT 1 FROM agentRun r WHERE r.userMessageId = m.id)
                  AND NOT EXISTS (SELECT 1 FROM agentRun r WHERE r.userMessageId = m.id AND r.status = 'running')
                ORDER BY m.id LIMIT ?
                """, arguments: [after?.description ?? "0", limit]).compactMap { try Self.chatTurnUpload(db, directory, turnId: $0, version: 0) }
        }
    }

    public func hasChatHistory() throws -> Bool {
        try writer.read { try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM message)") ?? false }
    }

    private static func chatTurnUpload(_ db: Database, _ directory: URL, turnId: EntityID, version: Int) throws -> ChatTurnUpload? {
        guard let user = try Message.fetchOne(db, key: turnId.description),
              let conversation = try Conversation.fetchOne(db, key: user.conversationId.description) else { return nil }
        let conversationId = user.conversationId
        let turn = turnId.description, runs = "SELECT id FROM agentRun WHERE userMessageId = ?"
        let transcript = try Row.fetchAll(db, sql: "SELECT * FROM agentTranscript WHERE runId IN (\(runs)) ORDER BY sequence", arguments: [turn])
        let sources = transcript.map { $0["id"] as String }
        let images = try Row.fetchAll(db, sql: "SELECT * FROM messageImage WHERE messageId = ? ORDER BY rowid", arguments: [turn])
        let rows: [String: [Row]] = [
            "message": try Row.fetchAll(db, sql: "SELECT * FROM message WHERE id = ? OR agentRunId IN (\(runs)) ORDER BY createdAt, id", arguments: [turn, turn]),
            "agentRun": try Row.fetchAll(db, sql: "SELECT * FROM agentRun WHERE userMessageId = ? ORDER BY rowid", arguments: [turn]),
            "agentTranscript": transcript,
            "agentToolExecution": try Row.fetchAll(db, sql: "SELECT * FROM agentToolExecution WHERE conversationId = ? AND assistantMessageId IN (SELECT value FROM json_each(?))",
                                                   arguments: [conversationId.description, try AgentJSON.encode(sources)]),
            "messageImage": images,
        ]
        var encoded = rows.mapValues { $0.map(ChatRelayRows.encode) }
        encoded["messageImage"] = images.map { row in
            var image = ChatRelayRows.encode(row)
            image["removedAt"] = NSNull()
            return image
        }
        let payload = try JSONSerialization.data(withJSONObject: ["rows": encoded], options: [.sortedKeys])
        let uploadable = images.filter { ($0["removedAt"] as Date?) == nil }.flatMap { row -> [ChatImage] in
            let id: EntityID = row["id"]
            var files: [ChatImage] = []
            if FileManager.default.fileExists(atPath: MessageImageFile.url(directory, id.description).path) {
                files.append(ChatImage(id: id, sha256: row["sha256"], mimeType: row["mimeType"]))
            }
            if let thumbnail: String = row["thumbnailSha256"], FileManager.default.fileExists(atPath: MessageImageFile.thumbnailURL(directory, id.description).path) {
                files.append(ChatImage(id: id, sha256: thumbnail, mimeType: "image/jpeg", thumbnail: true))
            }
            return files
        }
        return ChatTurnUpload(conversation: chatKey(conversation), turnId: turnId, version: version, payload: payload, images: uploadable)
    }

    public func observeChatUploads() -> ValueObservation<ValueReducers.RemoveDuplicates<ValueReducers.Fetch<Int>>> {
        ValueObservation.tracking { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM chatTurn t WHERE t.version > t.uploaded
                AND NOT EXISTS (SELECT 1 FROM agentRun r WHERE r.userMessageId = t.messageId AND r.status = 'running')
                """) ?? 0
        }.removeDuplicates()
    }

    public func chatUploaded(turnId: EntityID, version: Int) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE chatTurn SET uploaded = MAX(uploaded, ?) WHERE messageId = ?", arguments: [version, turnId.description])
        }
    }

    public func chatImageData(_ image: ChatImage) throws -> Data? {
        let directory = attachmentDirectory
        return try writer.read { db in
            image.thumbnail ? try MessageImageFile.readThumbnail(db, directory, id: image.id.description) : try MessageImageFile.read(db, directory, id: image.id.description)
        }
    }

    public func resetChatSync() throws {
        try writer.write { try $0.execute(sql: "DELETE FROM chatInbox; DELETE FROM chatTurn; UPDATE chatCursor SET seq = 0 WHERE id = 1") }
    }

    public func chatCursor() throws -> Int64 {
        try writer.read { try Int64.fetchOne($0, sql: "SELECT seq FROM chatCursor WHERE id = 1") ?? 0 }
    }

    public func receiveChat(_ events: [ChatIncoming]) throws {
        let now = clock()
        try writer.write { db in
            if let last = events.map(\.seq).max() {
                try db.execute(sql: "UPDATE chatCursor SET seq = MAX(seq, ?) WHERE id = 1", arguments: [last])
            }
            for event in events where event.deviceId != actorId {
                try db.execute(sql: "INSERT OR IGNORE INTO chatInbox (seq, conversation, turnId, payload, receivedAt) VALUES (?, ?, ?, ?, ?)",
                               arguments: [event.seq, event.conversation, event.turnId.description, String(decoding: event.payload, as: UTF8.self), now])
            }
        }
    }

    public func chatDownloads(fallback: Set<EntityID> = []) throws -> [ChatImage] {
        let directory = attachmentDirectory
        let payloads = try writer.read { try String.fetchAll($0, sql: "SELECT payload FROM chatInbox ORDER BY seq") }
        var images: [ChatImage] = []
        let deleted = Set(try writer.read { try EntityID.fetchAll($0, sql: "SELECT imageId FROM localPhotoDeletion") })
        for payload in payloads {
            for row in Self.chatRows(payload)["messageImage"] ?? [] where !(row["removedAt"] is String) {
                guard let id = (row["id"] as? String).flatMap({ EntityID($0) }), !deleted.contains(id), !Self.isShown(row, id, directory) else { continue }
                if let thumbnail = row["thumbnailSha256"] as? String, !fallback.contains(id) {
                    images.append(ChatImage(id: id, sha256: thumbnail, mimeType: "image/jpeg", thumbnail: true))
                } else if let sha256 = row["sha256"] as? String, let mimeType = row["mimeType"] as? String {
                    images.append(ChatImage(id: id, sha256: sha256, mimeType: mimeType))
                }
            }
        }
        return images
    }

    public func saveChatImage(_ image: ChatImage, data: Data) throws -> Bool {
        guard MessageImageFile.sha256(data) == image.sha256 else { return false }
        return try withFiles {
            guard try writer.read({ try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM localPhotoDeletion WHERE imageId = ?)", arguments: [image.id]) }) != true else { return false }
            if image.thumbnail {
                try FileManager.default.createDirectory(at: attachmentDirectory, withIntermediateDirectories: true)
                try data.write(to: MessageImageFile.thumbnailURL(attachmentDirectory, image.id.description), options: .atomic)
            } else {
                try MessageImageFile.write(attachmentDirectory, id: image.id.description, data: data)
            }
            try markFilesChanged()
            return true
        }
    }

    public func chatOriginalDownloads() throws -> [ChatImage] {
        let rows = try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT id, sha256, mimeType FROM messageImage WHERE removedAt IS NULL").map(ChatRelayRows.encode)
                + String.fetchAll(db, sql: "SELECT payload FROM chatInbox").flatMap { Self.chatRows($0)["messageImage"] ?? [] }
        }
        var images: [EntityID: ChatImage] = [:]
        let deleted = Set(try writer.read { try EntityID.fetchAll($0, sql: "SELECT imageId FROM localPhotoDeletion") })
        for row in rows where !(row["removedAt"] is String) {
            guard let id = (row["id"] as? String).flatMap(EntityID.init), let sha256 = row["sha256"] as? String,
                  let mimeType = row["mimeType"] as? String, !deleted.contains(id),
                  !FileManager.default.fileExists(atPath: MessageImageFile.url(attachmentDirectory, id.description).path) else { continue }
            images[id] = ChatImage(id: id, sha256: sha256, mimeType: mimeType)
        }
        return images.values.sorted { $0.id < $1.id }
    }

    // Thumbnails allow the message to be displayed even when its original is no longer in the relay.
    static func isShown(_ row: [String: Any], _ id: EntityID, _ directory: URL) -> Bool {
        let manager = FileManager.default
        return manager.fileExists(atPath: MessageImageFile.url(directory, id.description).path)
            || (row["thumbnailSha256"] is String && manager.fileExists(atPath: MessageImageFile.thumbnailURL(directory, id.description).path))
    }

    @discardableResult
    public func applyChatInbox(unavailable: Set<EntityID> = [], now: Date? = nil) throws -> Int {
        let now = now ?? clock(), directory = attachmentDirectory
        let events = try writer.read { try Row.fetchAll($0, sql: "SELECT * FROM chatInbox ORDER BY seq") }
        var blocked: Set<String> = [], applied = 0
        for event in events {
            let conversation: String = event["conversation"], seq: Int64 = event["seq"]
            guard !blocked.contains(conversation) else { continue }
            let outcome: ChatApply
            do {
                outcome = try writer.write { db -> ChatApply in
                    let outcome = try Self.apply(db, event, directory: directory, unavailable: unavailable, now: now)
                    if outcome != .waiting { try db.execute(sql: "DELETE FROM chatInbox WHERE seq = ?", arguments: [seq]) }
                    return outcome
                }
            } catch {
                try writer.write { try $0.execute(sql: "DELETE FROM chatInbox WHERE seq = ?", arguments: [seq]) }
                outcome = .rejected
            }
            switch outcome {
            case .applied: applied += 1
            case .waiting: blocked.insert(conversation)
            case .rejected: break
            }
        }
        return applied
    }

    static func chatRows(_ payload: String) -> [String: [[String: Any]]] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let rows = object["rows"] as? [String: Any] else { return [:] }
        return rows.compactMapValues { $0 as? [[String: Any]] }
    }

    private static func dropMissingReferences(_ db: Database, _ messages: inout [[String: Any]], expired: Bool) throws -> ChatApply? {
        for index in messages.indices {
            for (column, table) in [("expenseId", "expense"), ("targetLedgerId", "ledger")] {
                guard let id = messages[index][column] as? String,
                      try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(table) WHERE id = ?)", arguments: [id]) != true else { continue }
                guard expired else { return .waiting }
                messages[index][column] = NSNull()
            }
        }
        return nil
    }

    private static func markUnavailableImages(_ images: inout [[String: Any]], directory: URL, unavailable: Set<EntityID>, now: Date) -> ChatApply? {
        for index in images.indices where !(images[index]["removedAt"] is String) {
            guard let id = (images[index]["id"] as? String).flatMap({ EntityID($0) }) else { return .rejected }
            if isShown(images[index], id, directory) { continue }
            guard unavailable.contains(id) else { return .waiting }
            if case .string(let stamp) = now.databaseValue.storage { images[index]["removedAt"] = stamp }
        }
        return nil
    }

    private static func preservePhotoDeletions(_ db: Database, images: inout [[String: Any]], now: Date) throws {
        let ids = images.compactMap { $0["id"] as? String }
        let removed = Set(try String.fetchAll(db, sql: "SELECT CAST(imageId AS TEXT) FROM localPhotoDeletion WHERE imageId IN (SELECT value FROM json_each(?))",
                                             arguments: [try AgentJSON.encode(ids)]))
        for index in images.indices where removed.contains(images[index]["id"] as? String ?? "") {
            if case let .string(stamp) = now.databaseValue.storage { images[index]["removedAt"] = stamp }
        }
    }

    private static func apply(_ db: Database, _ event: Row, directory: URL, unavailable: Set<EntityID>, now: Date) throws -> ChatApply {
        let key: String = event["conversation"], turnId: EntityID = event["turnId"], receivedAt: Date = event["receivedAt"]
        let rows = chatRows(event["payload"])
        let turn = turnId.description
        let scope: ConversationScope
        if key == "home" {
            scope = .home
        } else {
            guard let ledgerId = EntityID(key) else { return .rejected }
            guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM ledger WHERE id = ?)", arguments: [key]) == true else { return .waiting }
            scope = .ledger(ledgerId)
        }
        let runs = rows["agentRun"] ?? [], runIds = Set(runs.compactMap { $0["id"] as? String })
        var messages = rows["message"] ?? []
        let transcript = rows["agentTranscript"] ?? [], entryIds = transcript.compactMap { $0["id"] as? String }
        let tools = rows["agentToolExecution"] ?? []
        var images = rows["messageImage"] ?? []
        guard runs.allSatisfy({ $0["userMessageId"] as? String == turn }),
              messages.contains(where: { $0["id"] as? String == turn && $0["role"] as? String == "user" }),
              messages.allSatisfy({ $0["id"] as? String == turn || runIds.contains($0["agentRunId"] as? String ?? "") }),
              transcript.allSatisfy({ runIds.contains($0["runId"] as? String ?? "") }),
              tools.allSatisfy({ entryIds.contains($0["assistantMessageId"] as? String ?? "") }),
              images.allSatisfy({ $0["messageId"] as? String == turn }) else { return .rejected }
        for message in messages where message["role"] as? String == "user" {
            guard (try? MessageAttachments.decode(message["payload"] as? String)) != nil else { return .rejected }
        }

        let expired = now.timeIntervalSince(receivedAt) > ChatRelayRows.referenceWait
        try preservePhotoDeletions(db, images: &images, now: now)
        if let pending = try dropMissingReferences(db, &messages, expired: expired) { return pending }
        if let pending = markUnavailableImages(&images, directory: directory, unavailable: unavailable, now: now) { return pending }

        let conversationId = try openConversation(db, scope: scope).id
        try importAgentHistory(db, conversationId)
        let conversation = conversationId.description
        try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
        let localRuns = "SELECT id FROM agentRun WHERE userMessageId = ?"
        let local = try Row.fetchAll(db, sql: "SELECT id, sequence FROM agentTranscript WHERE conversationId = ? AND runId IN (\(localRuns)) ORDER BY sequence",
                                     arguments: [conversation, turn])
        let kept = local.map { $0["id"] as String } == entryIds ? Dictionary(uniqueKeysWithValues: local.map { ($0["id"] as String, $0["sequence"] as Int) }) : [:]
        try db.execute(sql: """
            DELETE FROM agentToolExecution WHERE conversationId = ? AND assistantMessageId IN (SELECT id FROM agentTranscript WHERE runId IN (\(localRuns)));
            DELETE FROM agentTranscript WHERE runId IN (\(localRuns));
            DELETE FROM message WHERE agentRunId IN (\(localRuns)) AND id <> ?;
            UPDATE message SET agentRunId = NULL WHERE id = ?;
            DELETE FROM agentRun WHERE userMessageId = ?;
            DELETE FROM messageImage WHERE messageId = ? AND id NOT IN (SELECT value FROM json_each(?));
            """, arguments: [conversation, turn, turn, turn, turn, turn, turn, turn, try AgentJSON.encode(images.compactMap { $0["id"] as? String })])
        if kept.isEmpty, let first = local.first?["sequence"] as Int? {
            try db.execute(sql: "DELETE FROM contextSession WHERE conversationId = ? AND (coveredSequence >= ? OR id NOT IN (SELECT sessionId FROM contextRequest))",
                           arguments: [conversation, first])
        }

        try ChatRelayRows.insert(db, "message", messages.filter { $0["id"] as? String == turn }, conversationId: conversationId, upsertKey: "id")
        try ChatRelayRows.insert(db, "agentRun", runs, conversationId: conversationId)
        try ChatRelayRows.insert(db, "message", messages.filter { $0["id"] as? String != turn }, conversationId: conversationId, upsertKey: "id")
        try ChatRelayRows.insert(db, "messageImage", images, conversationId: nil, upsertKey: "id")
        try insertTranscript(db, transcript, conversationId: conversationId, turnId: turnId, kept: kept)
        try ChatRelayRows.insert(db, "agentToolExecution", tools, conversationId: conversationId)
        try db.execute(sql: "INSERT INTO chatTurn (messageId) VALUES (?) ON CONFLICT DO NOTHING", arguments: [turn])
        try db.execute(sql: "UPDATE chatTurn SET uploaded = version WHERE messageId = ?", arguments: [turn])
        try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [now, conversation])
        return .applied
    }

    // A local turn that is only starting keeps the tail, so its user message stays the last thing the model reads.
    private static func insertTranscript(_ db: Database, _ entries: [[String: Any]], conversationId: EntityID, turnId: EntityID, kept: [String: Int]) throws {
        let conversation = conversationId.description
        if !kept.isEmpty {
            try ChatRelayRows.insert(db, "agentTranscript", entries.map { entry in
                var entry = entry
                if let id = entry["id"] as? String, let sequence = kept[id] { entry["sequence"] = String(sequence) }
                return entry
            }, conversationId: conversationId)
            return
        }
        let running = "SELECT id FROM agentRun WHERE conversationId = ? AND status = 'running'"
        try db.execute(sql: "UPDATE agentTranscript SET sequence = -sequence WHERE conversationId = ? AND runId IN (\(running))", arguments: [conversation, conversation])
        var next = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(sequence), 0) FROM agentTranscript WHERE conversationId = ? AND sequence > 0", arguments: [conversation]) ?? 0
        try ChatRelayRows.insert(db, "agentTranscript", entries.map { entry in
            var entry = entry
            next += 1
            entry["sequence"] = String(next)
            return entry
        }, conversationId: conversationId)
        let tail = try String.fetchAll(db, sql: "SELECT id FROM agentTranscript WHERE conversationId = ? AND sequence < 0 ORDER BY sequence DESC", arguments: [conversation])
        for id in tail {
            next += 1
            try db.execute(sql: "UPDATE agentTranscript SET sequence = ? WHERE conversationId = ? AND id = ?", arguments: [next, conversation, id])
        }
        let newer = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM agentRun WHERE conversationId = ? AND userMessageId > ? AND status != 'running')",
                                      arguments: [conversation, turnId.description]) ?? false
        if newer { try renumberByTurn(db, conversation) }
    }

    // A turn older than ones already here (history transfer after live events) goes back in turn order; sessions summarize the old order, so they go.
    private static func renumberByTurn(_ db: Database, _ conversation: String) throws {
        let entries = try Row.fetchAll(db, sql: """
            SELECT t.id, t.sequence, r.userMessageId AS turn, r.status FROM agentTranscript t LEFT JOIN agentRun r ON r.id = t.runId
            WHERE t.conversationId = ?
            """, arguments: [conversation]).map { row -> (id: String, rank: Int, turn: Int64, sequence: Int) in
            let status: String? = row["status"], turn: Int64? = row["turn"]
            return (row["id"], status == "running" ? 2 : turn == nil ? 0 : 1, turn ?? 0, row["sequence"])
        }.sorted { ($0.rank, $0.turn, $0.sequence) < ($1.rank, $1.turn, $1.sequence) }
        for (index, entry) in entries.enumerated() {
            try db.execute(sql: "UPDATE agentTranscript SET sequence = ? WHERE conversationId = ? AND id = ?", arguments: [-(index + 1), conversation, entry.id])
        }
        try db.execute(sql: "UPDATE agentTranscript SET sequence = -sequence WHERE conversationId = ? AND sequence < 0", arguments: [conversation])
        try db.execute(sql: "DELETE FROM contextSession WHERE conversationId = ?", arguments: [conversation])
    }
}
