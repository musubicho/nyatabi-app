import Foundation
import GRDB
import LedgerDomain

public struct CloudImportConversation: Encodable, Sendable {
    public struct Head: Encodable, Sendable {
        public var id: EntityID
        public var scope: ConversationKind
        public var ledgerId: EntityID?
        public var referenceConversationId: EntityID?
        public var referenceUntil: Double?
        public var createdAt: Double
    }

    public struct Item: Encodable, Sendable {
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
        public var agentMessageId: String?
        public var createdAt: Double
        public var updatedAt: Double
    }

    public struct Entry: Encodable, Sendable {
        public var id: String
        public var sequence: Int
        public var sourceMessageId: String?
        public var payload: String
    }

    public var conversation: Head
    public var messages: [Item]
    public var transcript: [Entry]
}

private func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }

extension LedgerStore {
    public func cloudImportConversations() throws -> [CloudImportConversation] {
        try writer.read { db in
            let conversations = try Conversation.fetchAll(db, sql: """
                SELECT * FROM conversation c WHERE source = 'local' AND EXISTS(SELECT 1 FROM message m WHERE m.conversationId = c.id)
                ORDER BY scope = 'ledger', createdAt
                """)
            return try conversations.map { conversation in
                let messages = try Message.filter(Column("conversationId") == conversation.id.description).order(Column("createdAt"), Column("id")).fetchAll(db)
                let transcript = (try? Self.transcript(db, conversation.id).map { entry in
                    CloudImportConversation.Entry(id: entry.id, sequence: entry.sequence, sourceMessageId: entry.sourceMessageId,
                                                  payload: try Self.withoutPhotos(entry.payload))
                }) ?? []
                return CloudImportConversation(
                    conversation: .init(id: conversation.id, scope: conversation.scope, ledgerId: conversation.ledgerId,
                                        referenceConversationId: conversation.referenceConversationId,
                                        referenceUntil: conversation.referenceUntil.map(ms), createdAt: ms(conversation.createdAt)),
                    messages: messages.map {
                        .init(id: $0.id, role: $0.role, text: $0.text, status: $0.status, error: $0.error, kind: $0.kind, payload: $0.payload,
                              proposalState: $0.proposalState, expenseId: $0.expenseId, targetLedgerId: $0.targetLedgerId,
                              agentMessageId: $0.agentMessageId, createdAt: ms($0.createdAt), updatedAt: ms($0.updatedAt))
                    },
                    transcript: transcript)
            }
        }
    }

    private static func withoutPhotos(_ payload: String) throws -> String {
        var message = try AgentJSON.object(payload)
        guard message["role"] as? String == "user", let blocks = message["content"] as? [[String: Any]] else { return payload }
        message["content"] = blocks.map { $0["type"] as? String == "image" ? ["type": "text", "text": "(A photo the user sent, already handled at the time)"] : $0 }
        return try AgentJSON.encode(message)
    }
}
