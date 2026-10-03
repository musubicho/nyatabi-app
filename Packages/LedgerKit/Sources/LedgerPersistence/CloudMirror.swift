import Foundation
import GRDB
import LedgerDomain

public struct CloudConversation: Decodable, Sendable {
    public var id: EntityID
    public var scope: ConversationKind
    public var ledgerId: EntityID?
    public var referenceConversationId: EntityID?
    public var referenceUntil: Double?
    public var activeRunId: EntityID?
    public var createdAt: Double
    public var updatedAt: Double
}

public struct CloudImage: Decodable, Sendable {
    public var id: EntityID
    public var mimeType: String
    public var byteCount: Int
    public var sha256: String
}

public struct CloudMessage: Decodable, Sendable {
    public var id: EntityID
    public var role: MessageRole
    public var text: String
    public var status: MessageStatus
    public var error: String?
    public var kind: MessageKind
    public var payload: String?
    public var proposalState: ProposalState?
    public var expenseId: EntityID?
    public var targetLedgerId: EntityID?
    public var agentRunId: EntityID?
    public var agentMessageId: String?
    public var images: [CloudImage]?
    public var createdAt: Double
    public var updatedAt: Double
}

public struct CloudRetry: Sendable {
    public let user: Message
    public let images: [AgentImage]
    public let receiptId: EntityID?
}

private func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }

private func exists(_ db: Database, _ table: String, _ id: EntityID?) throws -> Bool {
    guard let id else { return false }
    return try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(table) WHERE id = ?)", arguments: [id.description]) ?? false
}

extension LedgerStore {
    public func openCloudConversation(scope: ConversationScope) throws -> Conversation {
        try writer.write { try Self.openConversation($0, scope: scope, source: .cloud) }
    }

    /// A local cloud conversation created before the server answered is renamed to the server's id, keeping what was already sent.
    public func mirrorCloudConversation(_ server: CloudConversation) throws -> Conversation? {
        try writer.write { db in
            let scope: ConversationScope
            if server.scope == .ledger {
                guard let ledgerId = server.ledgerId, try exists(db, "ledger", ledgerId) else { return nil }
                scope = .ledger(ledgerId)
            } else {
                scope = .home
            }
            let placeholder = try Self.findConversation(db, scope: scope, source: .cloud)
            let reference = try exists(db, "conversation", server.referenceConversationId) ? server.referenceConversationId : placeholder?.referenceConversationId
            var conversation = Conversation(id: server.id, ledgerId: server.ledgerId, scope: server.scope, referenceConversationId: reference,
                                            referenceUntil: server.referenceUntil.map(date) ?? placeholder?.referenceUntil,
                                            createdAt: date(server.createdAt), updatedAt: max(date(server.updatedAt), placeholder?.updatedAt ?? .distantPast),
                                            source: .cloud)
            if let placeholder, placeholder.id != server.id {
                try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
                let ids: StatementArguments = [server.id.description, placeholder.id.description]
                try db.execute(sql: "UPDATE conversation SET id = ? WHERE id = ?", arguments: ids)
                try db.execute(sql: "UPDATE message SET conversationId = ? WHERE conversationId = ?", arguments: ids)
                try db.execute(sql: "UPDATE agentRun SET conversationId = ? WHERE conversationId = ?", arguments: ids)
                try db.execute(sql: "UPDATE conversation SET referenceConversationId = ? WHERE referenceConversationId = ?", arguments: ids)
            }
            if conversation.referenceConversationId == placeholder?.id { conversation.referenceConversationId = server.id }
            try conversation.save(db)
            return conversation
        }
    }

    /// Assistant text is matched by agentMessageId because the phone streams it before the server assigns the row an id.
    public func mirrorCloudMessages(conversationId: EntityID, _ messages: [CloudMessage], activeRunId: EntityID?) throws {
        try writer.write { db in
            let conversation = conversationId.description
            var local: [(server: CloudMessage, id: EntityID)] = []
            for server in messages.sorted(by: { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }) {
                let byAgent = try server.agentMessageId.flatMap {
                    try Message.filter(Column("conversationId") == conversation && Column("agentMessageId") == $0).fetchOne(db)
                }
                let previous = try byAgent ?? Message.fetchOne(db, key: server.id.description)
                let settled = previous.map { $0.proposalState != nil && $0.proposalState != .pending } ?? false
                let expenseId = settled ? previous?.expenseId : server.expenseId ?? previous?.expenseId
                let targetLedgerId = previous?.targetLedgerId ?? server.targetLedgerId
                let message = Message(id: previous?.id ?? server.id, conversationId: conversationId, role: server.role, text: server.text,
                                      status: server.status, error: server.error, createdAt: date(server.createdAt), updatedAt: date(server.updatedAt),
                                      kind: server.kind, payload: server.payload, proposalState: settled ? previous?.proposalState : server.proposalState,
                                      expenseId: try exists(db, "expense", expenseId) ? expenseId : nil,
                                      agentRunId: previous?.conversationId == conversationId ? previous?.agentRunId : nil,
                                      agentMessageId: server.agentMessageId,
                                      targetLedgerId: try exists(db, "ledger", targetLedgerId) ? targetLedgerId : nil)
                try message.save(db)
                if let images = server.images {
                    for image in images {
                        try db.execute(sql: "INSERT OR IGNORE INTO messageImage (id, messageId, mimeType, byteCount, sha256, createdAt) VALUES (?, ?, ?, ?, ?, ?)",
                                       arguments: [image.id.description, message.id.description, image.mimeType, image.byteCount, image.sha256, date(server.createdAt)])
                    }
                    try db.execute(sql: "UPDATE messageImage SET removedAt = ? WHERE messageId = ? AND removedAt IS NULL AND CAST(id AS TEXT) NOT IN (SELECT value FROM json_each(?))",
                                   arguments: [Date(), message.id.description, String(decoding: try JSONEncoder().encode(images.map(\.id.description)), as: UTF8.self)])
                }
                local.append((server, message.id))
            }
            // User rows go first so each run is created with its own user message; a compaction row sits 1ms before it.
            for (server, id) in local.filter({ $0.0.role == .user }) + local.filter({ $0.0.role != .user }) {
                guard let runId = server.agentRunId else { continue }
                let userMessageId = server.role == .user ? id : try Self.latestUserMessage(db, conversationId, before: date(server.createdAt))
                guard let userMessageId, try Self.ensureCloudRun(db, conversationId, runId, userMessageId: userMessageId, at: date(server.createdAt)) else { continue }
                try db.execute(sql: "UPDATE message SET agentRunId = ? WHERE id = ?", arguments: [runId.description, id.description])
            }
            let now = Date()
            try db.execute(sql: "UPDATE agentRun SET status = 'complete', updatedAt = ? WHERE conversationId = ? AND status = 'running' AND id IS NOT ?",
                           arguments: [now, conversation, activeRunId?.description])
            if let activeRunId {
                if let user = try Self.latestUserMessage(db, conversationId, before: .distantFuture) {
                    _ = try Self.ensureCloudRun(db, conversationId, activeRunId, userMessageId: user, at: now)
                }
                try db.execute(sql: "UPDATE agentRun SET status = 'running', updatedAt = ? WHERE id = ?", arguments: [now, activeRunId.description])
            } else {
                try db.execute(sql: "DELETE FROM message WHERE conversationId = ? AND status = 'streaming'", arguments: [conversation])
            }
        }
    }

    public func appendCloudUserMessage(conversationId: EntityID, text: String, images: [AgentImage], receiptId: EntityID? = nil) throws -> Message {
        try withStoredImages(images) { stored in try writer.write { db in
            let now = Date()
            let id = EntityID()
            let user = Message(id: id, conversationId: conversationId, role: .user, text: text, status: .complete, createdAt: now, updatedAt: now,
                               agentMessageId: id.description)
            try user.insert(db)
            for image in stored { try Self.insertImage(db, image, messageId: id, at: now) }
            if let receiptId {
                try db.execute(sql: "INSERT INTO receiptInput(messageId, receiptId) VALUES (?, ?)", arguments: [id.description, receiptId.description])
            }
            try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [now, conversationId.description])
            return user
        } }
    }

    public func startCloudRun(conversationId: EntityID, userMessageId: EntityID, runId: EntityID) throws {
        try writer.write { db in
            let now = Date()
            try db.execute(sql: "UPDATE agentRun SET status = 'complete', updatedAt = ? WHERE conversationId = ? AND status = 'running' AND id <> ?",
                           arguments: [now, conversationId.description, runId.description])
            _ = try Self.ensureCloudRun(db, conversationId, runId, userMessageId: userMessageId, at: now)
            try db.execute(sql: "UPDATE agentRun SET status = 'running', updatedAt = ? WHERE id = ?", arguments: [now, runId.description])
            try db.execute(sql: "UPDATE message SET agentRunId = ? WHERE id = ? AND agentRunId IS NULL", arguments: [runId.description, userMessageId.description])
        }
    }

    /// Replayed deltas never overwrite text the server has already finalized.
    public func streamCloudText(conversationId: EntityID, runId: EntityID?, agentMessageId: String, text: String) throws -> (id: EntityID, isStreaming: Bool) {
        try writer.write { db in
            if let existing = try Message.filter(Column("conversationId") == conversationId.description && Column("agentMessageId") == agentMessageId).fetchOne(db) {
                guard existing.status == .streaming else { return (existing.id, false) }
                try db.execute(sql: "UPDATE message SET text = ?, updatedAt = ? WHERE id = ?", arguments: [text, Date(), existing.id.description])
                return (existing.id, true)
            }
            let now = Date()
            let message = Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: text, status: .streaming, createdAt: now,
                                  updatedAt: now, agentRunId: try exists(db, "agentRun", runId) ? runId : nil, agentMessageId: agentMessageId)
            try message.insert(db)
            return (message.id, true)
        }
    }

    public func dropCloudStreams(conversationId: EntityID) throws {
        try writer.write { try $0.execute(sql: "DELETE FROM message WHERE conversationId = ? AND status = 'streaming'", arguments: [conversationId.description]) }
    }

    public func failCloudTurn(conversationId: EntityID, error: String) throws -> Message {
        try writer.write { db in
            let now = Date()
            let message = Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .failed, error: error,
                                  createdAt: now, updatedAt: now)
            try message.insert(db)
            return message
        }
    }

    /// Only for failures the server never saw; the resend reuses the user message id so the server can recognize a turn it already started.
    public func takeCloudRetry(failed: Message) throws -> CloudRetry? {
        try writer.write { db in
            guard let userId = try Self.latestUserMessage(db, failed.conversationId, before: failed.createdAt),
                  let user = try Message.fetchOne(db, key: userId.description) else { return nil }
            let images = try Self.messageImages(db, attachmentDirectory, messageId: userId)
            let receiptId = try EntityID.fetchOne(db, sql: "SELECT receiptId FROM receiptInput WHERE messageId = ?", arguments: [userId.description])
            if failed.agentMessageId == nil { try failed.delete(db) }
            return CloudRetry(user: user, images: images, receiptId: receiptId)
        }
    }

    static func latestUserMessage(_ db: Database, _ conversationId: EntityID, before: Date) throws -> EntityID? {
        try EntityID.fetchOne(db, sql: "SELECT id FROM message WHERE conversationId = ? AND role = 'user' AND createdAt <= ? ORDER BY createdAt DESC, id DESC LIMIT 1",
                              arguments: [conversationId.description, before])
    }

    private static func ensureCloudRun(_ db: Database, _ conversationId: EntityID, _ runId: EntityID, userMessageId: EntityID, at: Date) throws -> Bool {
        if let run = try AgentRunRecord.fetchOne(db, key: runId.description) { return run.conversationId == conversationId }
        try AgentRunRecord(id: runId, conversationId: conversationId, userMessageId: userMessageId, status: .complete, createdAt: at, updatedAt: at).insert(db)
        return true
    }
}
