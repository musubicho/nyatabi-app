import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}
private func object(_ text: String?) throws -> [String: Any] {
    let text = try #require(text)
    return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}
private func repl() throws -> String {
    try json(["role": "assistant", "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
              "content": [["type": "toolCall", "id": "call-0", "name": "repl", "arguments": ["code": "tools.run('ledger.markDone', {})"]]],
              "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                        "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

// What tools.run commits: a direct operation the app already ran, with how to undo it, or a generic card waiting for the user.
private let donePayload = #"{"args":{},"id":"ledger.markDone","result":{"archived":true},"summary":"Marked Kyoto done","undo":{"ledger":"L1"},"v":1}"#
private let proposalPayload = #"{"args":{},"id":"ledger.delete","v":1}"#

private func runOperation(_ store: LedgerStore, _ conversation: EntityID, kind: String, payload: String) throws -> (EntityID, AgentToolExecution) {
    let run = try store.beginAgentRun(conversationId: conversation, text: "Mark it done").run
    let source = run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: run.id, id: source, payload: repl())
    let outcome = try LedgerStore.toolOutcome(["kind": kind, "targetLedgerId": NSNull(), "payload": payload])
    let made = try store.commitInnerCall(conversationId: conversation, runId: run.id, assistantMessageId: source, toolCallId: "call-0", innerId: "call-0:1",
                                         name: "run", arguments: #"{"id":"ledger.markDone","args":{}}"#, outcome: outcome)
    let result = try store.commitAgentTool(conversationId: conversation, runId: run.id, assistantMessageId: source, toolCallId: "call-0", name: "repl",
                                           arguments: #"{"code":"tools.run('ledger.markDone', {})"}"#, outcome: .read("Script completed"))
    try store.checkpointAgentMessage(conversationId: conversation, runId: run.id, id: run.id.description + ":2", payload: result.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: run.id, status: .complete)
    return (try #require(made.proposalId), made)
}

private func chat(_ store: LedgerStore) throws -> EntityID {
    try store.openConversation(ledgerId: store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger.id).id
}

private func message(_ store: LedgerStore, _ id: EntityID) throws -> Message {
    try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
}

@Test func aDirectOperationIsStoredWithItsUndoAndTheScriptGetsWhatTheAppReturned() throws {
    let store = try LedgerStore.inMemory()
    let (id, made) = try runOperation(store, try chat(store), kind: "operationDone", payload: donePayload)
    let stored = try message(store, id)
    #expect(stored.kind == .operationDone && stored.proposalState == .pending, "pending: the user can still undo it")
    #expect(try object(stored.payload)["undo"] as? [String: String] == ["ledger": "L1"])
    #expect(try object(stored.payload)["device"] as? String == store.actorId.description, "only the device that ran it can undo it")
    let text = try #require(((try object(made.resultJSON))["content"] as? [[String: Any]])?.first?["text"] as? String)
    let value = try object(text)
    #expect(value["status"] as? String == "done")
    #expect(value["result"] as? [String: Bool] == ["archived": true])
}

@Test func theNextUserMessageSettlesADirectOperationAndEndsItsUndo() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let (id, _) = try runOperation(store, conversation, kind: "operationDone", payload: donePayload)
    _ = try store.appendUserTurn(conversationId: conversation, text: "Thanks")
    #expect(try message(store, id).proposalState == .accepted)
    #expect(throws: ProposalError.self) { try store.beginOperationUndo(messageId: id) }
}

@Test func anUndoIsClaimedOnceAndAFailedUndoLeavesTheOperationDone() throws {
    let store = try LedgerStore.inMemory()
    let (id, _) = try runOperation(store, try chat(store), kind: "operationDone", payload: donePayload)
    let claimed = try store.beginOperationUndo(messageId: id)
    #expect(claimed.id == "ledger.markDone" && claimed.undo as? [String: String] == ["ledger": "L1"])
    #expect(try message(store, id).proposalState == .dismissed)
    #expect(throws: ProposalError.self) { try store.beginOperationUndo(messageId: id) }
    try store.failOperationUndo(messageId: id, reason: "The ledger changed since.")
    let failed = try message(store, id)
    #expect(failed.proposalState == .accepted)
    #expect(try object(failed.payload)["undoFailed"] as? String == "The ledger changed since.")
}

@Test func aGenericConfirmCardWaitsAcrossMessagesAndRecordsWhatRanOnce() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let (id, made) = try runOperation(store, conversation, kind: "operationProposal", payload: proposalPayload)
    #expect(made.resultJSON.contains("pending_confirmation"))
    _ = try store.appendUserTurn(conversationId: conversation, text: "Hmm")
    #expect(try message(store, id).proposalState == .pending, "a confirm card is a proposal: the chat moving on does not lapse it")
    let pending = try store.pendingOperationProposal(messageId: id)
    #expect(pending.id == "ledger.delete")
    try store.acceptOperationProposal(messageId: id, summary: "Deleted Kyoto", result: ["deleted": true])
    let accepted = try message(store, id)
    #expect(accepted.proposalState == .accepted)
    #expect((try object(accepted.payload)["done"] as? [String: Any])?["summary"] as? String == "Deleted Kyoto")
    #expect(throws: ProposalError.self) { try store.acceptOperationProposal(messageId: id, summary: "again", result: nil) }
}

@Test func theModelSeesOperationsInCards() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    _ = try runOperation(store, conversation, kind: "operationDone", payload: donePayload)
    let cards = try store.harnessProposalCards(conversationId: conversation.description)
    #expect(cards.compactMap { $0["kind"] as? String } == ["operationDone"])
}

@Test func aCallThatAlreadyRanAnswersFromItsRecord() throws {
    let store = try LedgerStore.inMemory()
    #expect(try store.operationRunReply(callId: "R1:call-0:1") == nil)
    try store.recordOperationRun(callId: "R1:call-0:1", reply: #"{"summary":"Marked Kyoto done"}"#)
    try store.recordOperationRun(callId: "R1:call-0:1", reply: #"{"summary":"again"}"#)
    #expect(try store.operationRunReply(callId: "R1:call-0:1") == #"{"summary":"Marked Kyoto done"}"#, "the first reply stands")
    try store.recordOperationRun(callId: "R2:call-0:1", reply: "{}", at: Date().addingTimeInterval(8 * 86_400))
    #expect(try store.operationRunReply(callId: "R1:call-0:1") == nil, "records older than a week are dropped")
}
