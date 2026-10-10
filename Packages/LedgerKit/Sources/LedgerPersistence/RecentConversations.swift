import Foundation
import GRDB
import LedgerDomain

public struct RecentConversation: Hashable, Sendable {
    public let conversation: Conversation
    public let ledger: Ledger?
    public let lastMessage: Message
}

extension LedgerStore {
    public func recentConversations(source: ConversationSource, ledgerId: EntityID? = nil, limit: Int) throws -> [RecentConversation] {
        try writer.read { try Self.recentConversations($0, source: source, ledgerId: ledgerId, limit: limit) }
    }

    public func observeRecentConversations(source: ConversationSource, ledgerId: EntityID? = nil,
                                           limit: Int) -> ValueObservation<ValueReducers.Fetch<[RecentConversation]>> {
        ValueObservation.tracking { try Self.recentConversations($0, source: source, ledgerId: ledgerId, limit: limit) }
    }

    static func recentConversations(_ db: Database, source: ConversationSource, ledgerId: EntityID?, limit: Int) throws -> [RecentConversation] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT c.id AS conversationId, m.id AS messageId, l.id AS ledgerId
            FROM conversation c
            JOIN message m ON m.id = (
                SELECT id FROM message
                WHERE conversationId = c.id AND kind NOT IN ('compaction', 'memoryUsed', 'memoryWritten', 'executionLocation') AND NOT (kind = 'text' AND text = '' AND payload IS NULL)
                ORDER BY createdAt DESC LIMIT 1)
            LEFT JOIN ledger l ON l.id = c.ledgerId
            WHERE c.source = ? AND (c.scope = 'home' OR (l.id IS NOT NULL AND l.deletedAt IS NULL)) AND (? IS NULL OR c.ledgerId = ?)
            ORDER BY m.createdAt DESC
            LIMIT ?
            """, arguments: [source.rawValue, ledgerId?.rawValue, ledgerId?.rawValue, limit])
        return try rows.compactMap { row in
            guard let conversation = try Conversation.fetchOne(db, key: row["conversationId"] as Int64),
                  let message = try Message.fetchOne(db, key: row["messageId"] as Int64) else { return nil }
            let ledger = try (row["ledgerId"] as Int64?).flatMap { try Ledger.fetchOne(db, key: $0) }
            return RecentConversation(conversation: conversation, ledger: ledger, lastMessage: message)
        }
    }
}
