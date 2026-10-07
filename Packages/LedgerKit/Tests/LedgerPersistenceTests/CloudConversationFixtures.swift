import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence

// Rows the phone kept as mirrors of server-side Cloud chats. Backups and storage accounting still have to handle them.
extension LedgerStore {
    func openCloudConversation(scope: ConversationScope) throws -> Conversation {
        try writer.write { try Self.openConversation($0, scope: scope, source: .cloud) }
    }

    func appendCloudUserMessage(conversationId: EntityID, text: String, images: [AgentImage]) throws -> Message {
        try withStoredImages(images) { stored in try writer.write { db in
            let now = Date()
            let id = EntityID()
            let user = Message(id: id, conversationId: conversationId, role: .user, text: text, status: .complete, createdAt: now, updatedAt: now,
                               agentMessageId: id.description)
            try user.insert(db)
            for image in stored { try Self.insertImage(db, image, messageId: id, at: now) }
            return user
        } }
    }

    func startCloudRun(conversationId: EntityID, userMessageId: EntityID, runId: EntityID) throws {
        try writer.write { db in
            let now = Date()
            try AgentRunRecord(id: runId, conversationId: conversationId, userMessageId: userMessageId, status: .complete, createdAt: now, updatedAt: now).insert(db)
            try db.execute(sql: "UPDATE message SET agentRunId = ? WHERE id = ? AND agentRunId IS NULL", arguments: [runId.description, userMessageId.description])
        }
    }
}
