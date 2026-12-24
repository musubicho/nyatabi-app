import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

@Test func excludedLedgerCannotBeListedOrReadByTheAgent() throws {
    let store = try LedgerStore.inMemory()
    let secret = try store.createLedger(name: "Private expenses", currency: "USD", myName: "Me").ledger
    let visible = try store.createLedger(name: "Shared trip", currency: "USD", myName: "Me").ledger
    let excluded: Set<String> = [secret.id.description]
    func read(_ method: String, _ arguments: [String]) throws -> Any {
        let data = try store.harnessCall(target: "reader", method: method,
            arguments: JSONSerialization.data(withJSONObject: arguments), excludingLedgerIds: excluded)
        return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }
    let ledgers = try #require(read("activeLedgers", []) as? [[String: Any]])
    #expect(ledgers.compactMap { $0["id"] as? String } == [visible.id.description])
    #expect(try read("ledger", [secret.id.description]) is NSNull)
    #expect(try read("ledgerFacts", [secret.id.description]) is NSNull)
    let facts = try #require(read("ledgerFacts", [visible.id.description]) as? [String: Any])
    #expect((facts["ledger"] as? [String: Any])?["name"] as? String == "Shared trip")
    #expect(try store.harnessLedger(id: secret.id.description)?["name"] as? String == "Private expenses")
}

@Test func aLockedLedgerWithholdsTheQuotedHomeChat() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let quoted = try store.appendUserTurn(conversationId: home.id, text: "Private hotel").user
    let trip = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Me").ledger
    let secret = try store.createLedger(name: "Private", currency: "USD", myName: "Me").ledger
    let conversation = try store.openConversation(ledgerId: trip.id)
    try store.writer.write {
        try $0.execute(sql: "UPDATE conversation SET referenceConversationId=?,referenceUntil=? WHERE id=?",
                       arguments: [home.id.description, Date().addingTimeInterval(60), conversation.id.description])
    }
    let until = try #require(try store.writer.read {
        try String.fetchOne($0, sql: "SELECT referenceUntil FROM conversation WHERE id=?", arguments: [conversation.id.description])
    })
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Plan the trip").run
    func read(_ method: String, _ arguments: [Any], excluding: Set<String>) throws -> Any {
        let data = try store.harnessCall(target: "reader", method: method,
            arguments: JSONSerialization.data(withJSONObject: arguments), excludingLedgerIds: excluding)
        return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }
    let references: [Any] = [home.id.description, until]
    let origin: [Any] = [run.id.description, "search", ["scope": "origin", "queries": ["hotel"]]]
    func matches(_ value: Any) -> [String] {
        ((value as? [String: Any])?["matches"] as? [[String: Any]] ?? []).compactMap { $0["message_id"] as? String }
    }

    #expect((try read("referenceMessages", references, excluding: []) as? [[String: Any]])?.compactMap { $0["id"] as? String } == [quoted.id.description])
    #expect(matches(try read("chatHistory", origin, excluding: [])) == [quoted.id.description])

    let locked: Set<String> = [secret.id.description]
    #expect((try read("referenceMessages", references, excluding: locked) as? [Any])?.isEmpty == true)
    let withheld = try #require(try read("chatHistory", origin, excluding: locked) as? [String: Any])
    #expect((withheld["error"] as? [String: Any])?["code"] as? String == "scope_unavailable")
    let snapshot = try #require(try JSONSerialization.jsonObject(with: store.handOff(runId: run.id, excludingLedgerIds: locked)) as? [String: Any])
    let reader = try #require(snapshot["reader"] as? [String: Any])
    #expect((reader["references"] as? [Any])?.isEmpty == true)
    #expect((reader["conversations"] as? [String: Any])?[home.id.description] == nil)
}
