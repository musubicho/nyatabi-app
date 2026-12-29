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
              "content": [["type": "toolCall", "id": "call-0", "name": "repl", "arguments": ["code": "tools.show_card({})"]]],
              "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                        "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

// What the harness's show_card commits: the compiled program and first tree, never the model's arguments.
private let cardPayload = #"{"compact":false,"data":{"tip":"Saver is enough"},"head":{"icon":"battery","title":"Trip battery"},"hooks":{"inputs":{},"state":{}},"program":"(function (h) { return function Body() {}; })","tree":[{"children":[],"id":"r/0","props":{"id":"footprint.tripDefault"},"type":"Setting"}],"v":1}"#

private func showCard(_ store: LedgerStore, _ conversation: EntityID, inner: String = "call-0:1") throws -> (EntityID, AgentToolExecution) {
    let run = try store.beginAgentRun(conversationId: conversation, text: "Can tracking use less battery?").run
    let source = run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: run.id, id: source, payload: repl())
    let outcome = try LedgerStore.toolOutcome(["kind": "uiCard", "targetLedgerId": NSNull(), "payload": cardPayload])
    let made = try store.commitInnerCall(conversationId: conversation, runId: run.id, assistantMessageId: source, toolCallId: "call-0", innerId: inner,
                                         name: "show_card", arguments: #"{"source":"export default function Body() {}"}"#, outcome: outcome)
    // The card ends the reply: the transcript closes with the repl result.
    let result = try store.commitAgentTool(conversationId: conversation, runId: run.id, assistantMessageId: source, toolCallId: "call-0", name: "repl",
                                           arguments: #"{"code":"tools.show_card({})"}"#, outcome: .read("Script completed"))
    try store.checkpointAgentMessage(conversationId: conversation, runId: run.id, id: run.id.description + ":2", payload: result.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: run.id, status: .complete)
    return (try #require(made.proposalId), made)
}

private func chat(_ store: LedgerStore) throws -> EntityID {
    try store.openConversation(ledgerId: store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger.id).id
}

private func card(_ store: LedgerStore, _ id: EntityID) throws -> Message {
    try #require(try store.writer.read { try Message.fetchOne($0, key: id.description) })
}

@Test func aShowCardCallStoresItsProgramAndTreeWithTheDeviceThatMadeIt() throws {
    let store = try LedgerStore.inMemory()
    let (id, made) = try showCard(store, try chat(store))
    #expect(!made.isError && made.resultJSON.contains("pending_confirmation"))
    let message = try card(store, id)
    #expect(message.kind == .uiCard && message.proposalState == .pending)
    let payload = try object(message.payload)
    #expect(payload["program"] as? String == "(function (h) { return function Body() {}; })")
    #expect(payload["device"] as? String == store.actorId.description)
    #expect(payload["source"] == nil, "the model's arguments are not what the card stores")
}

@Test func aBoundSettingChangeIsRecordedOncePerSettingFromItsFirstValue() throws {
    let store = try LedgerStore.inMemory()
    let (id, _) = try showCard(store, try chat(store))
    try store.recordUICardChange(messageId: id, setting: "footprint.tripDefault", from: "fine", to: "saver")
    try store.recordUICardChange(messageId: id, setting: "liveActivity.liveDistance", from: "true", to: "false")
    try store.recordUICardChange(messageId: id, setting: "footprint.tripDefault", from: "saver", to: "fine")
    let changes = try #require(try object(card(store, id).payload)["changes"] as? [[String: Any]])
    #expect(changes.map { $0["id"] as? String } == ["liveActivity.liveDistance"], "switching back to where it started leaves no change")
    try store.recordUICardChange(messageId: id, setting: "footprint.tripDefault", from: "fine", to: "saver")
    try store.saveUICardState(messageId: id, tree: [["id": "r/0", "type": "Text", "props": [:], "children": []]], hooks: ["state": [:], "inputs": ["worry": "rain"]])
    let saved = try object(card(store, id).payload)
    #expect((saved["changes"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["liveActivity.liveDistance", "footprint.tripDefault"])
    #expect((saved["hooks"] as? [String: Any])?["inputs"] as? [String: String] == ["worry": "rain"])
}

@Test func submittingACardAcceptsItWithItsValuesAndTheNextMessageClosesTheRest() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let (first, _) = try showCard(store, conversation)
    let (second, _) = try showCard(store, conversation)
    let answer = try ChoiceAnswer(messageId: second, scene: .card, values: [#"{"days":5,"worry":"rain"}"#], label: "5 days, rain")
    let run = try store.beginAgentRun(conversationId: conversation, text: "5 days, rain", answer: answer)
    #expect(try card(store, first).proposalState == .dismissed)
    let submitted = try card(store, second)
    #expect(submitted.proposalState == .accepted)
    let values = try #require((try object(submitted.payload)["submitted"] as? [String: Any]))
    #expect(values["summary"] as? String == "5 days, rain" && (values["values"] as? [String: Any])?["worry"] as? String == "rain")
    let user = try #require(try store.writer.read { try Message.fetchOne($0, key: run.run.userMessageId.description) })
    #expect(try user.answer?.modelText.contains(#""worry":"rain""#) == true)
    #expect(throws: ProposalError.notPending(.uiCard)) { try store.recordUICardChange(messageId: second, setting: "x", from: nil, to: "y") }
}

@Test func aCardAnswerMustBeOneJSONObject() throws {
    #expect(throws: AgentStoreError.invalidMessage(.choiceAnswer)) { _ = try ChoiceAnswer(messageId: EntityID(), scene: .card, values: ["rain"], label: "rain") }
    #expect(throws: AgentStoreError.invalidMessage(.choiceAnswer)) { _ = try ChoiceAnswer(messageId: EntityID(), scene: .card, values: ["{}", "{}"], label: "x") }
}

@Test func theCardsContextAndHistoryShowTheCardsWordsNotItsProgram() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try chat(store)
    let (id, _) = try showCard(store, conversation)
    try store.recordUICardChange(messageId: id, setting: "footprint.tripDefault", from: "fine", to: "saver")
    let cards = try store.harnessProposalCards(conversationId: conversation.description)
    #expect(cards.contains { $0["kind"] as? String == "uiCard" && ($0["payload"] as? String)?.contains("footprint.tripDefault") == true })
    let run = try store.beginAgentRun(conversationId: conversation, text: "and now?").run
    let found = try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["Trip battery"]])
    #expect((found["matches"] as? [[String: Any]])?.isEmpty == false)
    let program = try store.harnessChatHistory(runId: run.id.description, operation: "search", arguments: ["queries": ["function Body"], "mode": "literal"])
    #expect((program["matches"] as? [[String: Any]])?.isEmpty == true)
}
