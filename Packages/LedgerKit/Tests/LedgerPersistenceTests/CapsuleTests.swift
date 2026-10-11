import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

private func object(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func reply(_ text: String, call: (id: String, name: String, args: [String: Any])? = nil) throws -> String {
    var content: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
    if let call { content.append(["type": "toolCall", "id": call.id, "name": call.name, "arguments": call.args]) }
    return try json(["role": "assistant", "content": content, "api": "openai-completions", "provider": "openai", "model": "fixture",
                     "stopReason": call == nil ? "stop" : "toolUse", "timestamp": 1,
                     "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                               "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

private func started(_ store: LedgerStore, _ conversation: EntityID, _ text: String) throws -> PreparedAgentRun {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: text)
    let input = try object(Data(try #require(prepared.inputJSON).utf8))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: input["id"] as! String, payload: json(input["message"]!))
    try store.updateAgentText(conversationId: conversation, runId: prepared.run.id, messageId: prepared.run.id.description + ":1", text: "Half a repl")
    return prepared
}

@Test func handedOffRunCarriesItsStateAndWhatTheTurnCanRead() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    let prepared = try started(store, conversation, "Dinner 2400 yen")
    let snapshot = try object(store.handOff(runId: prepared.run.id))
    #expect(snapshot["conversationId"] as? String == conversation.description)
    #expect((snapshot["runs"] as? [[String: Any]])?.map { $0["status"] as? String } == ["running"])
    #expect((snapshot["transcript"] as? [[String: Any]])?.map { $0["id"] as? String } == [prepared.run.userMessageId.description])
    let reader = try #require(snapshot["reader"] as? [String: Any])
    #expect((reader["facts"] as? [String: Any])?[ledger.id.description] is [String: Any])
    #expect((reader["conversations"] as? [String: Any])?[conversation.description] is [String: Any])
    #expect(try store.writer.read { try Message.filter(Column("status") == "streaming").fetchCount($0) } == 0)
    try store.writer.write { try LedgerStore.failInterruptedStreams($0) }
    #expect(try store.writer.read { try AgentRunRecord.fetchOne($0, key: prepared.run.id.description) }?.status == .running)
    #expect(try store.handedOffRuns().map(\.id) == [prepared.run.id])
}

@Test func handOffDropsTheReplyThatStoppingTheLocalRunLeftBehind() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home).id
    let prepared = try started(store, conversation, "hi")
    var aborted = try object(Data(try reply("Half a repl").utf8))
    aborted["stopReason"] = "aborted"
    aborted["errorMessage"] = "Aborted"
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":1", payload: json(aborted))
    _ = try store.handOff(runId: prepared.run.id)
    #expect(try store.agentTranscript(conversationId: conversation).map(\.id) == [prepared.run.userMessageId.description])
    #expect(try store.writer.read { try Message.filter(Column("conversationId") == conversation.description).fetchAll($0) }.map(\.role) == [.user])
}

@Test func replayingAFinishedCapsuleBuildsTheReplyAndItsCard() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "USD", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    let prepared = try started(store, conversation, "Dinner 12.50")
    _ = try store.handOff(runId: prepared.run.id)
    let run = prepared.run.id.description, card = EntityID().description
    let args: [String: Any] = ["merchant": "Dinner", "amount": "12.50", "currency": "USD", "payer": "me"]
    let result = try json(["role": "toolResult", "toolCallId": "call-1", "toolName": "propose_expense",
                           "content": [["type": "text", "text": #"{"proposalId":"\#(card)","status":"pending_confirmation"}"#]],
                           "details": [:] as [String: Any], "isError": false, "timestamp": 2])
    let ops: [[String: Any]] = [
        ["op": "checkpoint", "id": run + ":1", "payload": try reply("", call: ("call-1", "propose_expense", args))],
        ["op": "commitToolExecution", "proposalId": card, "commit": ["conversationId": conversation.description, "runId": run, "assistantMessageId": run + ":1",
                                                                     "toolCallId": "call-1", "name": "propose_expense", "arguments": try json(args),
                                                                     "outcome": ["kind": "proposal", "targetLedgerId": NSNull()]]],
        ["op": "checkpoint", "id": run + ":2", "payload": result],
        ["op": "checkpoint", "id": run + ":3", "payload": try reply("Record it?")],
    ]
    try store.replayCapsule(runId: prepared.run.id, ops: JSONSerialization.data(withJSONObject: ops), status: "complete", reason: nil)
    let messages = try store.writer.read { try Message.filter(Column("conversationId") == conversation.description).order(Column("createdAt")).fetchAll($0) }
    #expect(messages.first { $0.kind == .proposal }?.id.description == card)
    #expect(messages.last?.text == "Record it?")
    #expect(!messages.contains { $0.status == .streaming || $0.status == .failed })
    #expect(try store.writer.read { try AgentRunRecord.fetchOne($0, key: run) }?.status == .complete)
    #expect(try store.handedOffRuns().isEmpty)
}

@Test func failedCapsuleEndsTheRunWithItsReason() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home).id
    let prepared = try started(store, conversation, "hi")
    _ = try store.handOff(runId: prepared.run.id)
    try store.replayCapsule(runId: prepared.run.id, ops: Data("[]".utf8), status: "failed", reason: "402 quotaExceeded")
    let run = try store.writer.read { try AgentRunRecord.fetchOne($0, key: prepared.run.id.description) }
    #expect(run?.status == .failed)
    #expect(run?.error == "402 quotaExceeded")
    #expect(try store.handedOffRuns().isEmpty)
}

@Test func onlyChatsWhoseLedgersAreOnTheServerCanBeHandedOff() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    let home = try store.openConversation(scope: .home).id
    #expect(try !store.canHandOff(conversationId: conversation))
    #expect(try !store.canHandOff(conversationId: home))
    try store.markShared(ledgerId: ledger.id)
    #expect(try store.canHandOff(conversationId: conversation))
    #expect(try store.canHandOff(conversationId: home))
}

private func finished(_ store: LedgerStore, _ conversation: EntityID, _ text: String) throws {
    let prepared = try started(store, conversation, text)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":1", payload: reply("ok"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
}

@Test func longChatsSendOnlyTheRunsOfTheTurnBeingFinished() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home).id
    for index in 0..<60 { try finished(store, conversation, "turn \(index)") }
    let prepared = try started(store, conversation, "last")
    let snapshot = try object(store.handOff(runId: prepared.run.id))
    #expect((snapshot["runs"] as? [[String: Any]])?.map { $0["id"] as? String } == [prepared.run.id.description])
}

@Test func homeCapsuleCarriesTheFactsOfEveryActiveLedger() throws {
    let store = try LedgerStore.inMemory()
    let (kyoto, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me")
    let (osaka, _) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "me")
    let prepared = try started(store, try store.openConversation(scope: .home).id, "hi")
    let facts = try #require((try object(store.handOff(runId: prepared.run.id))["reader"] as? [String: Any])?["facts"] as? [String: Any])
    #expect(Set(facts.keys) == [kyoto.id.description, osaka.id.description])
}

@Test func capsuleDoesNotSendExcludedLedgerData() throws {
    let store = try LedgerStore.inMemory()
    let visible = try store.createLedger(name: "Shared trip", currency: "USD", myName: "Me").ledger
    let secret = try store.createLedger(name: "Private expenses", currency: "USD", myName: "Me").ledger
    for scope: ConversationScope in [.home, .ledger(visible.id)] {
        let prepared = try started(store, try store.openConversation(scope: scope).id, "Analyze this trip")
        let snapshot = try object(store.handOff(runId: prepared.run.id, excludingLedgerIds: [secret.id.description]))
        let reader = try #require(snapshot["reader"] as? [String: Any])
        let active = try #require(reader["activeLedgers"] as? [[String: Any]])
        let ledgers = try #require(reader["ledgers"] as? [String: Any])
        let facts = try #require(reader["facts"] as? [String: Any])
        #expect(active.compactMap { $0["id"] as? String } == [visible.id.description])
        #expect(Set(ledgers.keys) == [visible.id.description])
        #expect(Set(facts.keys) == [visible.id.description])
    }
}

@Test func claimedCapsuleKeepsPendingCallAcrossRepeatedReplayAndRestart() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home).id
    let prepared = try started(store, conversation, "Find earlier messages")
    let runId = prepared.run.id
    _ = try store.handOff(runId: runId)
    let boundary = try JSONDecoder().decode(AgentExecutionBoundary.self, from: Data(try json([
        "location": "client", "runId": runId.description, "messageId": runId.description + ":1", "toolCallId": "history", "toolName": "search_chat_history",
    ]).utf8))
    try store.pauseAgentRun(boundary, generation: 1)
    try store.writer.write { try LedgerStore.failInterruptedStreams($0) }
    #expect(try store.pausedAgentRun(conversationId: conversation)?.id == runId)
    let ops: [[String: Any]] = [["op": "checkpoint", "id": runId.description + ":1",
                               "payload": try reply("I'll check the original.", call: ("history", "search_chat_history", ["queries": ["hotel"]]))]]
    for _ in 0..<2 { try store.replayCapsule(runId: runId, ops: JSONSerialization.data(withJSONObject: ops), status: "claimed", reason: nil) }
    #expect(try store.writer.read { try Message.filter(Column("agentMessageId") == runId.description + ":1").fetchAll($0).map(\.text) } == ["I'll check the original."])
    #expect(try store.handedOffRuns().count == 1)
    let resumed = try store.resumeExecutionRun(runId: runId, generation: 2)
    #expect(resumed.run.id == runId)
    #expect(try store.handedOffRuns().isEmpty)
    #expect(try store.pausedAgentRun(conversationId: conversation) == nil)
    #expect(throws: AgentStoreError.cannotResume) { try store.resumeExecutionRun(runId: runId, generation: 2) }
    let next = try object(store.handOff(runId: runId))
    let assistant = (next["transcript"] as? [[String: Any]])?.first { $0["id"] as? String == runId.description + ":1" }
    #expect(assistant != nil)
    try store.finishAgentRun(conversationId: conversation, runId: runId, status: .aborted)
    #expect(throws: AgentStoreError.staleRun) { try store.pauseAgentRun(boundary, generation: 3) }
}

@Test func cloudRunsWithoutAStoredRunSkipTheModelPinWhileStoredRunsKeepIt() throws {
    let store = try LedgerStore.inMemory()
    let model = AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:9/v1")!)
    let receiptRun = EntityID()
    try store.requireExecutionModel(runId: receiptRun, model: model)
    #expect(try store.executionModel(runId: receiptRun) == nil)

    let conversation = try store.openConversation(scope: .home).id
    let chatRun = try started(store, conversation, "hi").run.id
    try store.requireExecutionModel(runId: chatRun, model: model)
    #expect(try store.executionModel(runId: chatRun) != nil)
    #expect(throws: AgentError.self) { try store.requireExecutionModel(runId: chatRun, model: AgentModel(id: "other", api: .openAI, baseURL: model.baseURL)) }
}
