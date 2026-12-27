import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func encode(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

// The card as a script's propose_import call leaves it: a pending importProposal message. ImportEvalBridge uses it too.
func importCard(_ store: LedgerStore, conversation: EntityID, _ args: [String: Any], target: EntityID? = nil) throws -> EntityID {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "import")
    let assistant: [String: Any] = [
        "role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
        "content": [["type": "toolCall", "id": "call-0", "name": "propose_import", "arguments": args]],
        "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                  "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]],
    ]
    let id = prepared.run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: id, payload: try encode(assistant))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: id, toolCallId: "call-0",
                                              name: "propose_import", arguments: try encode(args), outcome: .accepted(.importProposal, targetLedgerId: target))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":2", payload: execution.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    return try #require(execution.proposalId)
}

private var rows: [[String: Any]] { [
    ["row": 2, "merchant": "Ichiran", "amount": "2980", "currency": "JPY", "payer": "Innei", "occurred_at": "2026-09-12", "consumers": ["Innei", "Alice"]],
    ["row": 3, "merchant": "Hotel", "amount": "30000", "currency": "JPY", "payer": "Alice", "occurred_at": "2026-09-12T15:00", "category": "lodging",
     "shares": [["member": "Innei", "amount": "20000"], ["member": "alice", "amount": "10000"]]],
] }
private var newTrip: [String: Any] { ["name": "Osaka", "currency": "JPY", "members": ["Alice"], "myName": "Innei",
                                      "startsOn": "2026-09-10", "endsOn": "2026-09-15", "timeZone": "Asia/Tokyo"] }

private func expenses(_ store: LedgerStore, _ ledgerId: EntityID) throws -> [(String, Int64, String)] {
    try store.writer.read { db in
        try Row.fetchAll(db, sql: """
            SELECT e.merchant, SUM(p.amountMinor) AS total, e.occurredAt FROM expense e JOIN expensePayment p ON p.expenseId = e.id
            WHERE e.ledgerId = ? GROUP BY e.id ORDER BY e.merchant
            """, arguments: [ledgerId.description]).map { ($0["merchant"], $0["total"], ($0["occurredAt"] as Date).ISO8601Format()) }
    }
}

private func count(_ store: LedgerStore, _ table: String) throws -> Int {
    try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)") ?? 0 }
}

@Suite struct ImportProposalTests {
    @Test func homeImportCreatesTheTripWithItsPeopleExpensesAndPlansOnce() throws {
        let store = try LedgerStore.inMemory()
        try store.setBillingAccess(proExpiresAt: .distantFuture)
        try store.setProfileName("innei-profile")
        let home = try store.openConversation(scope: .home)
        let id = try importCard(store, conversation: home.id, ["file": "F1", "new_ledger": newTrip, "expenses": rows,
                                                           "plans": [["row": 9, "kind": "sight", "title": "Fushimi Inari", "startDate": "2026-09-13", "startTime": "09:00"]],
                                                           "unrecognized": [["row": 5, "reason": "Repayment"]]])
        let ledgerId = try store.acceptImport(messageId: id)
        let ledger = try #require(try store.writer.read { try Ledger.fetchOne($0, key: ledgerId.description) })
        #expect(ledger.name == "Osaka" && ledger.startsOn == "2026-09-10" && ledger.timeZone == "Asia/Tokyo")
        // The file's name for the user names the owner, so its rows resolve to them.
        #expect(Set(try store.participants(ledgerId: ledgerId).map(\.name)) == ["Innei", "Alice"])
        #expect(try expenses(store, ledgerId).map { [$0.0, String($0.1), $0.2] } == [
            ["Hotel", "30000", "2026-09-12T06:00:00Z"], ["Ichiran", "2980", "2026-09-11T15:00:00Z"],
        ])
        #expect(try store.writer.read { try String.fetchAll($0, sql: "SELECT title FROM plan WHERE ledgerId = ?", arguments: [ledgerId.description]) } == ["Fushimi Inari"])
        let message = try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
        #expect(message.proposalState == .accepted && message.targetLedgerId == ledgerId)
        #expect(try store.openConversation(scope: .ledger(ledgerId)).referenceConversationId == home.id)
        #expect(throws: ProposalError.notPending(.importCard)) { try store.acceptImport(messageId: id) }
    }

    @Test func theCardNamesEachCurrencyItsExpensesUseOnce() throws {
        var mixed = rows
        mixed[1]["currency"] = "eur"
        mixed.append(["merchant": "Train", "amount": "12.00", "currency": "EUR", "payer": "Innei", "occurred_at": "2026-09-13"])
        let payload = try encode(["file": "F1", "expenses": mixed])
        #expect(try ImportProposal.decode(payload).currencies == ["EUR", "JPY"])
    }

    @Test func ledgerChatImportsIntoItsLedger() throws {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Tokyo", currency: "JPY", members: ["Alice"], myName: "Innei")
        let chat = try store.openConversation(ledgerId: ledger.id)
        let id = try importCard(store, conversation: chat.id, ["file": "F1", "expenses": rows])
        #expect(try store.acceptImport(messageId: id) == ledger.id)
        #expect(try expenses(store, ledger.id).count == 2)
    }

    @Test func aRowTheLedgerCannotTakeRollsBackTheWholeImport() throws {
        let store = try LedgerStore.inMemory()
        try store.setBillingAccess(proExpiresAt: .distantFuture)
        let home = try store.openConversation(scope: .home)
        var bad = rows
        bad[1]["payer"] = "Carol"
        let id = try importCard(store, conversation: home.id, ["file": "F1", "new_ledger": newTrip, "expenses": bad])
        let before = try (count(store, "ledger"), count(store, "expense"), count(store, "action"))
        #expect(throws: ImportError.row(3, .unknownMember("Carol"))) { try store.acceptImport(messageId: id) }
        #expect(try (count(store, "ledger"), count(store, "expense"), count(store, "action")) == before)
        let message = try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
        #expect(message.proposalState == .pending)
    }

    @Test func aCompletedLedgerTakesNoImport() throws {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Tokyo", currency: "JPY", members: ["Alice"], myName: "Innei")
        let chat = try store.openConversation(ledgerId: ledger.id)
        let id = try importCard(store, conversation: chat.id, ["file": "F1", "expenses": rows])
        try store.writer.write { try $0.execute(sql: "UPDATE ledger SET archivedAt = ? WHERE id = ?", arguments: [Date(), ledger.id.description]) }
        #expect(throws: ProposalError.ledgerUnavailable(.inactiveLedger)) { try store.acceptImport(messageId: id) }
        #expect(try expenses(store, ledger.id).isEmpty)
    }
}
