import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}
private func object(_ text: String?) throws -> [String: Any] {
    let data = Data(try #require(text).utf8)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}
private func assistant(tool: String? = nil, args: String = "{}", text: String = "") throws -> String {
    var content: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
    if let tool { content.append(["type": "toolCall", "id": "call-0", "name": tool, "arguments": try object(args)]) }
    return try json(["role": "assistant", "content": content, "api": "openai-completions", "provider": "openai", "model": "fixture",
                     "stopReason": tool == nil ? "stop" : "toolUse", "timestamp": 1,
                     "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                               "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

private let placeArgs = #"{"question":"你现在在哪？","refs":[1,2]}"#
private let placeCard = #"{"center":{"latitude":35.0037,"longitude":135.7788},"places":[{"distanceM":40,"latitude":35.004,"longitude":135.779,"name":"% Arabica","placeId":"A","ref":1},{"distanceM":130,"latitude":35.0045,"longitude":135.78,"name":"八坂之塔","placeId":"B","ref":2}],"question":"你现在在哪？","scene":"place"}"#

private func askTurn(_ store: LedgerStore, _ conversation: EntityID, text: String, tool: String = "ask_place", args: String = placeArgs,
                     card: String = placeCard) throws -> Message {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: text)
    let run = prepared.run.id
    try store.checkpointAgentMessage(conversationId: conversation, runId: run, id: "\(run):1", payload: assistant(tool: tool, args: args, text: "附近有这几个地方。"))
    let execution = try store.commitAgentTool(conversationId: conversation, runId: run, assistantMessageId: "\(run):1", toolCallId: "call-0",
                                              name: tool, arguments: args, outcome: .nearby(#"{"status":"shown"}"#, card))
    #expect(!execution.isError)
    try store.checkpointAgentMessage(conversationId: conversation, runId: run, id: "\(run):2", payload: execution.resultJSON)
    // An ask tool ends the turn: the transcript stops at its result, with no closing assistant message.
    try store.finishAgentRun(conversationId: conversation, runId: run, status: .complete)
    return try #require(try store.writer.read {
        try Message.filter(Column("agentRunId") == run.description && Column("kind") == "choice").fetchOne($0)
    })
}

private func chat(_ store: LedgerStore) throws -> EntityID {
    try store.openConversation(ledgerId: store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger.id).id
}

private let arabica = Candidate(name: "% Arabica", address: "京都市东山区星野町 87-5", latitude: 35.004, longitude: 135.779, providerId: "A", provider: "apple")

@Test func anAskToolCardBecomesAPendingChoiceInItsRun() throws {
    let store = try LedgerStore.inMemory()
    let card = try askTurn(store, try chat(store), text: "记录一下我现在在哪")
    #expect(card.role == .assistant && card.proposalState == .pending && card.payload == placeCard)
}

@Test func onlyTheNearbySearchAndAskToolsMayLeaveACard() throws {
    let store = try LedgerStore.inMemory()
    #expect(throws: AgentStoreError.invalidMessage(.nearbyTool)) {
        _ = try askTurn(store, try chat(store), text: "x", tool: "query_expenses", args: "{}")
    }
}

@Test func tappingAnOptionAcceptsThatCardAndDismissesOtherPendingOnes() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let older = try askTurn(store, conversation, text: "我在哪")
    // Asking again is a new user message, so the older card lapses before the new one appears.
    let card = try askTurn(store, conversation, text: "记录一下我现在在哪")
    #expect(try store.writer.read { try Message.fetchOne($0, key: older.id.description) }?.proposalState == .dismissed)

    let answer = try ChoiceAnswer(messageId: card.id, scene: .place, values: ["A"], label: "% Arabica", place: arabica, ref: 1)
    let next = try store.beginAgentRun(conversationId: conversation, text: "我在这里", answer: answer)
    let settled = try #require(try store.writer.read { try Message.fetchOne($0, key: card.id.description) })
    #expect(settled.proposalState == .accepted)
    let chosen = try #require(try object(settled.payload)["answer"] as? [String: Any])
    #expect(chosen["values"] as? [String] == ["A"] && chosen["label"] as? String == "% Arabica")
    #expect(try object(settled.payload)["scene"] as? String == "place")
    let user = try #require(try store.writer.read { try Message.fetchOne($0, key: next.run.userMessageId.description) })
    #expect(try MessageAttachments.decode(user.payload).answer == answer)
}

@Test func editingTheAnswerMessageKeepsItsPick() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let card = try askTurn(store, conversation, text: "我在哪")
    let answer = try ChoiceAnswer(messageId: card.id, scene: .place, values: ["A"], label: "% Arabica", place: arabica, ref: 1)
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "我在这里", answer: answer)
    let input = try object(prepared.inputJSON)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: try #require(input["id"] as? String),
                                    payload: json(try #require(input["message"])))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: "\(prepared.run.id):1", payload: assistant(text: "好的"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    _ = try store.restartTurn(conversationId: conversation, userMessageId: prepared.run.userMessageId, text: "我在这儿", places: [])
    let user = try #require(try store.writer.read { try Message.fetchOne($0, key: prepared.run.userMessageId.description) })
    #expect(user.text == "我在这儿" && user.answer == answer)
}

@Test func aLocalTurnSettlesTheCardItAnswers() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let card = try askTurn(store, conversation, text: "我在哪")
    let answer = try ChoiceAnswer(messageId: card.id, scene: .place, values: ["A"], label: "% Arabica", place: arabica, ref: 1)
    let turn = try store.appendUserTurn(conversationId: conversation, text: "我在这里", answer: answer)
    #expect(turn.user.answer == answer)
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.id.description) }?.proposalState == .accepted)
}

@Test func anAnswerMustPointAtAPendingCardOfTheSameScene() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let card = try askTurn(store, conversation, text: "我在哪")
    let wrongScene = try ChoiceAnswer(messageId: card.id, scene: .date, values: ["2026-11-21"], label: "11/21")
    #expect(throws: AgentStoreError.invalidMessage(.choiceAnswer)) { _ = try store.beginAgentRun(conversationId: conversation, text: "11/21", answer: wrongScene) }
    let unknown = try ChoiceAnswer(messageId: EntityID(), scene: .place, values: ["A"], label: "% Arabica", place: arabica)
    #expect(throws: AgentStoreError.invalidMessage(.choiceAnswer)) { _ = try store.beginAgentRun(conversationId: conversation, text: "我在这里", answer: unknown) }
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.id.description) }?.proposalState == .pending)
}

@Test func thePlaceAnswerTellsTheModelItIsWhereTheUserIsNow() throws {
    let place = try MessageAttachments(answer: ChoiceAnswer(messageId: EntityID(rawValue: 9), scene: .place, values: ["A"], label: "% Arabica", place: arabica))
    let text = try place.modelTexts.joined()
    #expect(text.contains("ask_place") && text.contains("current location") && text.contains("35.004") && !text.contains("not their current location"))
    let date = try MessageAttachments(answer: ChoiceAnswer(messageId: EntityID(rawValue: 9), scene: .date, values: ["2026-11-21"], label: "11/21"))
    #expect(try date.modelTexts.joined().contains("2026-11-21"))
    let people = try MessageAttachments(answer: ChoiceAnswer(messageId: EntityID(rawValue: 9), scene: .people, values: ["P1", "P2"], label: "我、百合"))
    #expect(try people.modelTexts.joined().contains("我、百合"))
}

@Test func attachmentPayloadsWithAndWithoutAnAnswerStillDecode() throws {
    let old = try MessageAttachments.decode(#"{"places":[{"name":"Komori","latitude":35.0,"longitude":135.7}]}"#)
    #expect(old.answer == nil && old.places.count == 1)
    let answer = try ChoiceAnswer(messageId: EntityID(rawValue: 9), scene: .date, values: ["2026-11-21"], label: "11/21")
    let round = try MessageAttachments.decode(try MessageAttachments(answer: answer).payload)
    #expect(round.answer == answer && !round.isEmpty)
    #expect(throws: (any Error).self) { _ = try ChoiceAnswer(messageId: EntityID(rawValue: 9), scene: .people, values: [], label: "x") }
}

// An answer from a newer app (a scene this one does not know) is dropped, not the message: a turn that carries one still syncs.
@Test func anAnswerThisAppCannotReadLeavesTheRestOfTheMessage() throws {
    let place = #"{"name":"Komori","latitude":35.0,"longitude":135.7}"#
    let newer = try MessageAttachments.decode(#"{"places":["# + place + #"],"answer":{"messageId":"9","scene":"poll","values":["a"],"label":"A"}}"#)
    #expect(newer.answer == nil && newer.places.count == 1)
}
