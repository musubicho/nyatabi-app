import Foundation
import LedgerPersistence
@testable import LedgerSync
import Testing

// The relay turns any chat card kind a device does not list into empty text for that device, so the hello has to list every
// kind this version reads, the newest cards included.
@Test func theHelloListsEveryChatMessageKindThisVersionReads() throws {
    let text = try SyncOutbound.hello(ledgers: [], chatCursor: 0).encoded()
    let hello = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    let kinds = try #require(hello["messageKinds"] as? [String])
    #expect(Set(kinds) == Set(MessageKind.allCases.map(\.rawValue)))
    for card in ["openScreen", "settingsChange", "importProposal", "actionProposal", "choice", "expenseBackfill"] { #expect(kinds.contains(card), "\(card)") }
}
