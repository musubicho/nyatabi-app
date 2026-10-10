import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

enum DebugSeedHistory {
    // A plain message row has no agent transcript entry, so only search_chat_history can find it.
    static func seed(_ store: LedgerStore, text: String) throws {
        let conversation = try store.openConversation(scope: .home)
        try store.writer.write { db in
            let exists = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM message WHERE conversationId = ? AND text = ?)",
                                           arguments: [conversation.id.description, text]) ?? false
            guard !exists else { return }
            let sent = Date().addingTimeInterval(-3 * 24 * 3600)
            try db.execute(sql: "INSERT INTO message(id, conversationId, role, text, status, createdAt, updatedAt) VALUES (?, ?, 'user', ?, 'complete', ?, ?)",
                           arguments: [EntityID().description, conversation.id.description, text, sent, sent])
        }
    }
}
