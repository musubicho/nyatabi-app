import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func encode(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

// The card as a propose_action call leaves it: a pending actionProposal message.
private func card(_ store: LedgerStore, conversation: EntityID, _ args: [String: Any], target: EntityID? = nil) throws -> EntityID {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "export")
    let assistant: [String: Any] = [
        "role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
        "content": [["type": "toolCall", "id": "call-0", "name": "propose_action", "arguments": args]],
        "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                  "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]],
    ]
    let id = prepared.run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: id, payload: try encode(assistant))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: id, toolCallId: "call-0",
                                              name: "propose_action", arguments: try encode(args), outcome: .accepted(.actionProposal, targetLedgerId: target))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":2", payload: execution.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    return try #require(execution.proposalId)
}

private func state(_ store: LedgerStore, _ id: EntityID) throws -> ProposalState? {
    try store.writer.read { try Message.fetchOne($0, key: id.description) }?.proposalState
}

@Suite struct ActionProposalTests {
    @Test func theCardReadsItsActionAndKeepsADayOnlyForAnItineraryLink() throws {
        #expect(try ActionProposal.decode(#"{"action":"share_itinerary","date":" 2026-09-13 "}"#) == ActionProposal(action: .shareItinerary, date: "2026-09-13"))
        #expect(try ActionProposal.decode(#"{"action":"share_itinerary"}"#) == ActionProposal(action: .shareItinerary, date: nil))
        #expect(try ActionProposal.decode(#"{"action":"export_excel","date":"2026-09-13","ledger":"Osaka"}"#) == ActionProposal(action: .exportExcel, date: nil))
        #expect(throws: ProposalError.malformed(.actionJSON)) { try ActionProposal.decode(#"{"action":"delete"}"#) }
        #expect(throws: ProposalError.malformed(.actionJSON)) { try ActionProposal.decode("{}") }
        #expect(ActionProposal(action: .markDone).needsOwner && !ActionProposal(action: .exportExcel).needsOwner && !ActionProposal(action: .inviteLink).needsOwner)
        #expect(ActionProposal(action: .exportExcel).isRepeatable && !ActionProposal(action: .reopen).isRepeatable)
    }

    @Test func aHomeCardTargetsItsLedgerAndIsListedAndSearchableAsACard() throws {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "me")
        let home = try store.openConversation(scope: .home)
        let id = try card(store, conversation: home.id, ["action": "export_excel", "ledger": "Osaka"], target: ledger.id)
        let message = try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
        #expect(message.kind == .actionProposal && message.proposalState == .pending && message.targetLedgerId == ledger.id)
        let cards = try store.harnessProposalCards(conversationId: home.id.description)
        #expect(cards.map { $0["kind"] as? String } == ["actionProposal"])
        #expect(cards.first?["targetLedgerName"] as? String == "Osaka")
        try store.prepareChatHistoryText()
        #expect(try store.writer.read { try String.fetchOne($0, sql: "SELECT normalized FROM chatHistoryText WHERE messageId = ?", arguments: [id.description]) }?.contains("export_excel") == true)
    }

    // Tapping export twice, or after the answer, is fine. A card dismissed while its action was starting (Not Now during
    // an export's paywall check) stays dismissed, and the action finishing is not an error.
    @Test func runningTheActionAnswersThePendingCardOnce() throws {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "me")
        let chat = try store.openConversation(scope: .ledger(ledger.id))
        let export = try card(store, conversation: chat.id, ["action": "export_excel"])
        try store.acceptAction(messageId: export)
        #expect(try state(store, export) == .accepted)
        try store.acceptAction(messageId: export)
        #expect(try state(store, export) == .accepted)
        let done = try card(store, conversation: chat.id, ["action": "mark_done"])
        try store.dismissProposal(messageId: done)
        try store.acceptAction(messageId: done)
        #expect(try state(store, done) == .dismissed)
    }
}
