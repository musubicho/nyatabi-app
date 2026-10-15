import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private let ledger = EntityID(rawValue: 42)
private let trigger = EntityID(rawValue: 1001)

private func agentCard(seq: Int64, state: GroupCardState, resolvedBy: String? = nil) -> GroupMessage {
    GroupMessage(id: EntityID(rawValue: 1002), ledgerId: ledger, ordinal: 2, seq: seq, senderUserId: nil, senderDeviceId: EntityID(rawValue: 0),
                 senderParticipantId: GroupMessage.agentParticipantId, senderName: "Musubi", kind: .agentCard, body: "", mentions: [], replyTo: trigger,
                 images: [], reactions: [:], createdAt: Date(timeIntervalSince1970: 2), editedAt: nil, deletedAt: nil,
                 agent: GroupAgentInfo(invokedBy: "p1", invokedByUserId: "u1", points: 3, triggerId: trigger),
                 card: GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: #"{"merchant":"Ramen","amount":"1200"}"#),
                 cardState: state, resolvedBy: resolvedBy)
}

@Test func storesAgentRepliesAndCardsWithTheirResolution() throws {
    let store = try GroupStore.inMemory()
    var reply = agentCard(seq: 1, state: .pending)
    reply.id = EntityID(rawValue: 1003)
    reply.ordinal = 3
    reply.seq = 2
    reply.kind = .text
    reply.body = "Logged it?"
    reply.card = nil
    reply.cardState = nil
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [agentCard(seq: 1, state: .pending), reply])

    let stored = try store.messages(ledgerId: ledger, before: nil, limit: 10)
    #expect(stored == [agentCard(seq: 1, state: .pending), reply])
    #expect(stored.map(\.isAgent) == [true, true])
    #expect(stored[1].agent?.points == 3 && stored[1].card == nil)

    let resolved = agentCard(seq: 3, state: .accepted, resolvedBy: "p1")
    #expect(try store.apply(ledgerId: ledger, prevSeq: 2, messages: [resolved]) == .applied(inserted: []))
    #expect(try store.message(id: resolved.id) == resolved)
}

@Test func migratingFromV2KeepsMessagesAndLeavesTheAgentFieldsEmpty() throws {
    let queue = try DatabaseQueue()
    try GroupStore.migrator.migrate(queue, upTo: "group-v2")
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO groupMessage (id, ledgerId, ordinal, seq, senderUserId, senderDeviceId, senderParticipantId, senderName, kind, body, mentions,
              replyTo, images, reactions, createdAt, editedAt, deletedAt, location)
            VALUES (1001, 42, 1, 1, 'peer', 2, 'p', 'Peer', 'text', 'hi', '[]', NULL, '[]', '{}', 1000, NULL, NULL, NULL)
            """)
    }
    let store = try GroupStore(writer: queue)
    let migrated = try #require(try store.message(id: trigger))
    #expect(migrated.body == "hi" && !migrated.isAgent)
    #expect(migrated.agent == nil && migrated.card == nil && migrated.cardState == nil && migrated.resolvedBy == nil)

    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [agentCard(seq: 2, state: .dismissed, resolvedBy: "p1")])
    #expect(try store.message(id: EntityID(rawValue: 1002))?.cardState == .dismissed)
}
