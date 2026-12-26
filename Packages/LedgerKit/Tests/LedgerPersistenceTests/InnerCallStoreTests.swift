import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}
private func repl(_ tool: String = "repl") throws -> String {
    try json(["role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
              "content": [["type": "toolCall", "id": "call-0", "name": tool, "arguments": ["code": "proposeExpense({})"]]],
              "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                        "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}
private func expense(_ merchant: String) -> String { #"{"amount":"12.50","currency":"USD","merchant":"\#(merchant)","payer":"me"}"# }

private func setup(_ tool: String = "repl") throws -> (LedgerStore, EntityID, EntityID, String) {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Test", currency: "USD", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Record dinner and taxi").run
    let source = run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation.id, runId: run.id, id: source, payload: repl(tool))
    return (store, conversation.id, run.id, source)
}

private func commit(_ store: LedgerStore, _ conversation: EntityID, _ run: EntityID, _ source: String, inner: String, name: String = "propose_expense",
                    call: String = "call-0", payload: String) throws -> AgentToolExecution {
    try store.commitInnerCall(conversationId: conversation, runId: run, assistantMessageId: source, toolCallId: call, innerId: inner, name: name,
                              arguments: payload, outcome: .accepted(.proposal, targetLedgerId: nil))
}

@Test func oneScriptCreatesSeveralPendingCardsLinkedToTheRun() throws {
    let (store, conversation, run, source) = try setup()
    let dinner = try commit(store, conversation, run, source, inner: "call-0:1", payload: expense("Dinner"))
    let taxi = try commit(store, conversation, run, source, inner: "call-0:2", payload: expense("Taxi"))
    #expect(!dinner.isError && !taxi.isError && dinner.proposalId != taxi.proposalId)
    let dinnerId = try #require(dinner.proposalId)
    #expect(dinner.resultJSON.contains("pending_confirmation") && dinner.resultJSON.contains(dinnerId.description))
    let cards = try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchAll($0) }
    #expect(Set(cards.map(\.id)) == Set([dinner.proposalId, taxi.proposalId].compactMap { $0 }))
    #expect(cards.allSatisfy { $0.agentRunId == run && $0.proposalState == .pending })
    #expect(Set(cards.compactMap { $0.payload }) == [expense("Dinner"), expense("Taxi")])
}

@Test func committingTheSameInnerCallAgainReturnsTheFirstCard() throws {
    let (store, conversation, run, source) = try setup()
    let first = try commit(store, conversation, run, source, inner: "call-0:1", payload: expense("Dinner"))
    let again = try commit(store, conversation, run, source, inner: "call-0:1", payload: expense("Dinner"))
    #expect(again.proposalId == first.proposalId && again.resultJSON == first.resultJSON)
    #expect(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 1)
}

@Test func anInnerCallMustBelongToAReplCallAndNameACardTool() throws {
    let (store, conversation, run, source) = try setup()
    for (inner, call, name) in [("call-9:1", "call-9", "propose_expense"), ("call-1:1", "call-0", "propose_expense"), ("call-0:1", "call-0", "query_expenses")] {
        #expect(throws: AgentStoreError.identityConflict) {
            try commit(store, conversation, run, source, inner: inner, name: name, call: call, payload: expense("Dinner"))
        }
    }
    let (other, otherConversation, otherRun, otherSource) = try setup("propose_expense")
    #expect(throws: AgentStoreError.identityConflict) {
        try commit(other, otherConversation, otherRun, otherSource, inner: "call-0:1", payload: expense("Dinner"))
    }
    #expect(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 0)
}

@Test func aRecoveredReplCommitsUnderTheResumedRunAndKeepsCardsFromBeforeTheKill() throws {
    let (store, conversation, run, source) = try setup()
    let before = try commit(store, conversation, run, source, inner: "call-0:1", payload: expense("Dinner"))
    try store.writer.write { try LedgerStore.interruptRunningAgents($0) }
    let resumed = try #require(try store.resumeAgentRun(runId: run)).run.id
    let recover = { (inner: String, merchant: String, recovered: EntityID?) in
        try store.commitInnerCall(conversationId: conversation, runId: resumed, assistantMessageId: source, toolCallId: "call-0", innerId: inner,
                                  name: "propose_expense", arguments: expense(merchant), outcome: .accepted(.proposal, targetLedgerId: nil), recoveredRunId: recovered)
    }
    #expect(throws: AgentStoreError.identityConflict) { try recover("call-0:2", "Taxi", nil) }
    #expect(try recover("call-0:1", "Dinner", resumed).proposalId == before.proposalId)
    let taxi = try recover("call-0:2", "Taxi", resumed)
    #expect(!taxi.isError && taxi.proposalId != before.proposalId)
    #expect(try store.writer.read { try Message.filter(Column("kind") == "proposal").fetchCount($0) } == 2)
}

@Test func replAndPollResultsCommitAsReadsAndMayCarryANearbyCard() throws {
    #expect(LedgerStore.readTools.isSuperset(of: ["repl", "poll"]) && !LedgerStore.readTools.contains("run_code"))
    let (store, conversation, run, source) = try setup()
    let card = #"{"status":"ok","backend":"lite","fetchedAt":1,"eligible":[],"places":[]}"#
    let execution = try store.commitAgentTool(conversationId: conversation, runId: run, assistantMessageId: source, toolCallId: "call-0", name: "repl",
                                              arguments: #"{"code":"proposeExpense({})"}"#, outcome: .nearby(#"{"value":1,"logs":[]}"#, card))
    #expect(!execution.isError)
    #expect(try store.writer.read { try Message.filter(Column("kind") == "nearbyResult").fetchCount($0) } == 1)
}

// The repl declarations describe these results (Packages/Harness/src/tools/history.ts); keep the key sets in step.
@Test func historyResultsKeepTheKeysTheScriptDeclarationsDescribe() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home)
    let message = Message(id: EntityID(), conversationId: conversation.id, role: .user, text: "京都 早餐 1200", status: .complete,
                          createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 1), kind: .text)
    try store.writer.write { try message.insert($0) }
    let run = try store.beginAgentRun(conversationId: conversation.id, text: "Find it").run
    let item: Set<String> = ["message_id", "sent_at", "role", "source", "text", "truncated", "attachments", "current_card_state", "offset"]
    let search = try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["京都"]])
    #expect(Set(search.keys).isSubset(of: ["matches", "has_more", "coverage", "next_cursor"]))
    let matches = try #require(search["matches"] as? [[String: Any]])
    #expect(!matches.isEmpty && matches.allSatisfy { Set($0.keys).isSubset(of: item) })
    let read = try store.harnessChatHistory(runId: run.id.description, operation: "read", arguments: ["anchor_message_id": message.id.description])
    #expect(Set(read.keys).isSubset(of: ["messages", "coverage", "previous_cursor", "next_cursor"]))
    #expect((read["messages"] as? [[String: Any]] ?? []).allSatisfy { Set($0.keys).isSubset(of: item) })
}

@Test func anOpenScreenCardIsShownWithNothingToConfirm() throws {
    let (store, conversation, run, source) = try setup()
    let payload = #"{"screen":"settings.widgets"}"#
    let decoded = try LedgerStore.toolOutcome(["kind": "openScreen", "targetLedgerId": NSNull()])
    let shown = try store.commitInnerCall(conversationId: conversation, runId: run, assistantMessageId: source, toolCallId: "call-0", innerId: "call-0:1",
                                          name: "open_screen", arguments: payload, outcome: decoded)
    #expect(!shown.isError && shown.resultJSON.contains(#"\"status\":\"awaiting_tap\""#) && !shown.resultJSON.contains("pending_confirmation"))
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "openScreen").fetchOne($0) })
    #expect(card.proposalState == nil && card.payload == payload && card.agentRunId == run)
}

@Test func aSettingsCardWaitsInCardsUntilTheUserAppliesIt() throws {
    let (store, conversation, run, source) = try setup()
    let payload = #"{"changes":[{"id":"widget.showAmounts.lock","value":"false"}]}"#
    let decoded = try LedgerStore.toolOutcome(["kind": "settingsChange", "targetLedgerId": NSNull()])
    let made = try store.commitInnerCall(conversationId: conversation, runId: run, assistantMessageId: source, toolCallId: "call-0", innerId: "call-0:1",
                                         name: "propose_settings_change", arguments: payload, outcome: decoded)
    let id = try #require(made.proposalId)
    #expect(!made.isError && made.resultJSON.contains("pending_confirmation"))
    let listed = try store.harnessProposalCards(conversationId: conversation.description)
    #expect(listed.map { $0["kind"] as? String } == ["settingsChange"] && listed.first?["state"] as? String == "pending")

    try store.acceptSettingsChange(messageId: id)
    #expect(try store.harnessProposalCards(conversationId: conversation.description).first?["state"] as? String == "accepted")
    // Applied once: a second tap, or a dismissed card, is refused.
    #expect(throws: ProposalError.self) { try store.acceptSettingsChange(messageId: id) }
}

@Test func aFeedbackCardWaitsForTheUserToSendIt() throws {
    let (store, conversation, run, source) = try setup()
    let payload = #"{"title":"Card said updated, place did not change","happened":"h","expected":"e","actual":"a"}"#
    let made = try store.commitInnerCall(conversationId: conversation, runId: run, assistantMessageId: source, toolCallId: "call-0", innerId: "call-0:1",
                                         name: "feedback", arguments: payload, outcome: try LedgerStore.toolOutcome(["kind": "feedback", "targetLedgerId": NSNull()]))
    let id = try #require(made.proposalId)
    #expect(!made.isError && made.resultJSON.contains("awaiting_tap"))
    let card = try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
    #expect(card.kind == .feedback && card.proposalState == .pending && card.agentRunId == run)
    #expect(try store.harnessProposalCards(conversationId: conversation.description).map { $0["kind"] as? String } == ["feedback"])

    try store.markFeedbackSent(messageId: id)
    #expect(try store.harnessProposalCards(conversationId: conversation.description).first?["state"] as? String == "accepted")
    // Sent once: a second send, like a dismissed card, is refused.
    #expect(throws: ProposalError.notPending(.feedbackCard)) { try store.markFeedbackSent(messageId: id) }
}
