import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}
private func object(_ text: String) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
}
private func assistant(_ args: [String] = [], text: String = "", stop: String = "toolUse", tool: String = "propose_expense") throws -> String {
    var content: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
    content += try args.enumerated().map { ["type": "toolCall", "id": "call-\($0.offset)", "name": tool, "arguments": try object($0.element)] }
    return try json(["role": "assistant", "content": content, "api": "openai-completions", "provider": "openai", "model": "fixture",
                     "stopReason": stop, "timestamp": 1,
                     "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                               "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}
private func setup(_ store: LedgerStore) throws -> (EntityID, EntityID, PreparedAgentRun) {
    let (ledger, _) = try store.createLedger(name: "Test", currency: "USD", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let prepared = try store.beginAgentRun(conversationId: conversation.id, text: "晚饭 12.50")
    return (ledger.id, conversation.id, prepared)
}

private let nearbyArgs = #"{"need":"recommend","query":"cafe"}"#
private let nearbyCard = #"{"status":"ok","backend":"lite","fetchedAt":1790000000000,"eligible":[1,2],"places":[{"ref":1,"placeId":"A","name":"Komori","latitude":35.004,"longitude":135.779,"distanceM":40},{"ref":2,"placeId":"B","name":"Kamo","latitude":35.005,"longitude":135.779,"distanceM":150}]}"#

@Test func nearbyOutcomeMapsToACardOnlyWhenItCarriesOne() throws {
    guard case .nearby(let text, let card, let choice) = try LedgerStore.toolOutcome(["text": "model text", "card": nearbyCard]) else { Issue.record("expected a nearby outcome"); return }
    #expect(text == "model text" && card == nearbyCard && !choice)
    guard case .nearby(_, _, true) = try LedgerStore.toolOutcome(["text": "pick", "card": nearbyCard, "choice": true]) else { Issue.record("expected a pick card"); return }
    guard case .read("plain") = try LedgerStore.toolOutcome(["text": "plain"]) else { Issue.record("expected a read outcome"); return }
}

@Test func nearbySearchKeepsItsCardBesideTheModelText() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":1",
                                    payload: assistant([nearbyArgs], tool: "search_nearby_places"))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                              toolCallId: "call-0", name: "search_nearby_places", arguments: nearbyArgs, outcome: .nearby("model text", nearbyCard))
    #expect(!execution.isError && execution.resultJSON.contains("model text") && !execution.resultJSON.contains("placeId"))
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "nearbyResult").fetchOne($0) })
    #expect(card.payload == nearbyCard && card.agentRunId == prepared.run.id && card.role == .assistant)
}

@Test func finishingARunMovesTheNearbyCardUnderTheReplyAndKeepsTheCitedEligiblePlaces() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let input = try object(#require(prepared.inputJSON))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: input["id"] as! String, payload: json(input["message"]!))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":1",
                                    payload: assistant([nearbyArgs], tool: "search_nearby_places"))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                              toolCallId: "call-0", name: "search_nearby_places", arguments: nearbyArgs, outcome: .nearby("model text", nearbyCard))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":2", payload: execution.resultJSON)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":3",
                                    payload: assistant(text: "Kamo [2] for lattes, Komori [1] to sit, not [7].", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    let messages = try store.writer.read { try Message.filter(Column("agentRunId") == prepared.run.id.description).order(Column("createdAt")).fetchAll($0) }
    #expect(messages.map(\.kind) == [.text, .text, .nearbyResult])
    #expect(messages.map(\.role) == [.user, .assistant, .assistant])
    let payload = try object(#require(messages.last?.payload))
    #expect(payload["cited"] as? [Int] == [2, 1])
}

@Test func googleResultsExpireAfterThirtyDaysLeavingOnlyPlaceIdsAndNoReplyText() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let runId = prepared.run.id.description
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":1", payload: assistant([nearbyArgs], tool: "search_nearby_places"))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: runId + ":1",
                                              toolCallId: "call-0", name: "search_nearby_places", arguments: nearbyArgs,
                                              outcome: .nearby(#"{"places":[{"name":"Komori"}]}"#, nearbyCard))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":2", payload: execution.resultJSON)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":3", payload: assistant(text: "Komori [1] is quiet.", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    let fetchedAt = Date(timeIntervalSince1970: 1_790_000_000)

    try store.expireGoogleContent(now: fetchedAt.addingTimeInterval(29 * 86_400))
    #expect(try store.writer.read { try Message.filter(Column("agentRunId") == runId && Column("kind") == "text" && Column("role") == "assistant").fetchOne($0) }?.text == "Komori [1] is quiet.")

    try store.expireGoogleContent(now: fetchedAt.addingTimeInterval(31 * 86_400))
    let messages = try store.writer.read { try Message.filter(Column("agentRunId") == runId).fetchAll($0) }
    let card = try object(#require(messages.first { $0.kind == .nearbyResult }?.payload))
    #expect(card["status"] as? String == "expired")
    #expect(card["cited"] as? [Int] == [1])
    #expect((card["places"] as? [[String: Any]])?.map { $0.keys.sorted() } == [["placeId", "ref"], ["placeId", "ref"]])
    #expect(messages.filter { $0.kind == .text && $0.role == .assistant }.allSatisfy { $0.text.isEmpty })
    let stored = try store.writer.read { db in
        try String.fetchAll(db, sql: "SELECT payload FROM agentTranscript WHERE runId = ?", arguments: [runId])
            + String.fetchAll(db, sql: "SELECT result FROM agentToolExecution WHERE assistantMessageId LIKE ?", arguments: [runId + ":%"])
    }
    #expect(!stored.isEmpty && stored.allSatisfy { !$0.contains("Komori") })
}

@Test func aMalformedTranscriptRowDoesNotStopTheExpiryOfTheRest() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let runId = prepared.run.id.description
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":1", payload: assistant([nearbyArgs], tool: "search_nearby_places"))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: runId + ":1",
                                              toolCallId: "call-0", name: "search_nearby_places", arguments: nearbyArgs,
                                              outcome: .nearby(#"{"places":[{"name":"Komori"}]}"#, nearbyCard))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":2", payload: execution.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    try store.writer.write { try $0.execute(sql: "UPDATE agentTranscript SET payload = 'not json' WHERE id = ?", arguments: [runId + ":1"]) }

    try store.expireGoogleContent(now: Date(timeIntervalSince1970: 1_790_000_000 + 31 * 86_400))
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "nearbyResult").fetchOne($0) })
    #expect(try object(#require(card.payload))["status"] as? String == "expired")
    #expect(try store.writer.read { try String.fetchOne($0, sql: "SELECT payload FROM agentTranscript WHERE id = ?", arguments: [runId + ":2"]) }?.contains("Komori") == false)
}

@Test func anInterruptedRunStillSettlesItsNearbyCardSoTheChatShowsIt() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":1",
                                    payload: assistant([nearbyArgs], tool: "search_nearby_places"))
    _ = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: prepared.run.id.description + ":1",
                                  toolCallId: "call-0", name: "search_nearby_places", arguments: nearbyArgs, outcome: .nearby("model text", nearbyCard))
    try store.writer.write { try LedgerStore.failInterruptedStreams($0) }
    let card = try #require(try store.writer.read { try Message.filter(Column("kind") == "nearbyResult").fetchOne($0) })
    #expect(try object(#require(card.payload))["cited"] as? [Int] == [])
}

@Test func googleResultsInsideAReplScriptExpireToo() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let runId = prepared.run.id.description
    let code = #"{"code":"searchNearbyPlaces({ query: 'cafe', need: 'recommend' })"}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":1", payload: assistant([code], tool: "repl"))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: runId + ":1",
                                              toolCallId: "call-0", name: "repl", arguments: code,
                                              outcome: .nearby(#"{"value":{"places":[{"name":"Komori"}]},"logs":[]}"#, nearbyCard))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":2", payload: execution.resultJSON)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":3", payload: assistant(text: "Komori [1] is quiet.", stop: "stop"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)

    try store.expireGoogleContent(now: Date(timeIntervalSince1970: 1_790_000_000).addingTimeInterval(31 * 86_400))
    let stored = try store.writer.read { db in
        try String.fetchAll(db, sql: "SELECT payload FROM agentTranscript WHERE runId = ?", arguments: [runId])
            + String.fetchAll(db, sql: "SELECT result FROM agentToolExecution WHERE assistantMessageId LIKE ?", arguments: [runId + ":%"])
    }
    #expect(!stored.isEmpty && stored.allSatisfy { !$0.contains("Komori") })
}

@Test func aReplScriptsPickCardAndBackfillCardBecomeTheirOwnCards() throws {
    let store = try LedgerStore.inMemory()
    let (_, conversation, prepared) = try setup(store)
    let runId = prepared.run.id.description
    let pick = #"{"code":"return tools.ask_date({ question: 'Which day?', dates: ['2026-12-24', '2026-12-25'] })"}"#
    let fill = #"{"code":"return tools.propose_backfill({ from: '2026-12-25T00:00', to: '2026-12-25T21:00' })"}"#
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":1", payload: assistant([pick, fill], tool: "repl"))
    let first = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: runId + ":1", toolCallId: "call-0", name: "repl",
                                          arguments: pick, outcome: .nearby("Script completed", #"{"scene":"date","question":"Which day?","dates":["2026-12-24","2026-12-25"]}"#, choice: true))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: runId + ":2", payload: first.resultJSON)
    _ = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: runId + ":1", toolCallId: "call-1", name: "repl",
                                  arguments: fill, outcome: .generated("Script completed", #"{"currency":"JPY","stays":[],"recorded":[]}"#, .expenseBackfill))
    let cards = try store.writer.read { try Message.filter(sql: "kind IN ('choice', 'expenseBackfill', 'nearbyResult')").order(Column("createdAt")).fetchAll($0) }
    #expect(cards.map(\.kind) == [.choice, .expenseBackfill])
    #expect(cards.allSatisfy { $0.proposalState == .pending })
}
