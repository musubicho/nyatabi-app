import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func insert(_ store: LedgerStore, _ conversation: Conversation, _ role: MessageRole, _ text: String, at: Date,
                    kind: MessageKind = .text, status: MessageStatus = .complete) throws {
    let message = Message(id: EntityID(), conversationId: conversation.id, role: role, text: text, status: status,
                          createdAt: at, updatedAt: at, kind: kind)
    try store.writer.write { try message.insert($0) }
}

@Test func recentConversationsAreNewestFirstAndSkipEmptyHiddenAndDeleted() throws {
    let store = try LedgerStore.inMemory()
    let (tokyo, _) = try store.createLedger(name: "Tokyo", currency: "JPY", myName: "innei")
    let (gone, _) = try store.createLedger(name: "Gone", currency: "JPY", myName: "innei")
    let now = Date()

    let deleted = try store.openConversation(scope: .ledger(gone.id))
    try insert(store, deleted, .user, "old", at: now)
    try store.deleteLedger(id: gone.id)
    let (osaka, _) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "innei")

    let home = try store.openConversation(scope: .home)
    try insert(store, home, .user, "plan osaka", at: now.addingTimeInterval(-300))
    try insert(store, home, .assistant, "Here's a plan", at: now.addingTimeInterval(-299))
    try insert(store, home, .assistant, "", at: now.addingTimeInterval(-298), kind: .compaction)

    let trip = try store.openConversation(scope: .ledger(tokyo.id))
    try insert(store, trip, .user, "dinner 6800", at: now.addingTimeInterval(-60))
    try insert(store, trip, .assistant, "", at: now.addingTimeInterval(-59), status: .streaming)

    _ = try store.openConversation(scope: .ledger(osaka.id))

    let cloud = try store.openCloudConversation(scope: .ledger(osaka.id))
    try insert(store, cloud, .user, "cloud only", at: now)

    let recent = try store.recentConversations(source: .local, limit: 10)
    #expect(recent.map(\.conversation.id) == [trip.id, home.id])
    #expect(recent.map(\.lastMessage.text) == ["dinner 6800", "Here's a plan"])
    #expect(recent.map(\.ledger?.id) == [tokyo.id, nil])
    #expect(try store.recentConversations(source: .local, limit: 1).map(\.conversation.id) == [trip.id])
    #expect(try store.recentConversations(source: .local, ledgerId: tokyo.id, limit: 10).map(\.conversation.id) == [trip.id])
    #expect(try store.recentConversations(source: .local, ledgerId: osaka.id, limit: 10).isEmpty)
    #expect(try store.recentConversations(source: .cloud, limit: 10).map(\.conversation.id) == [cloud.id])
}
