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
