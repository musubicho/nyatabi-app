import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

private func assistant(tool: String, args: [String: Any]) throws -> String {
    try json(["role": "assistant", "content": [["type": "toolCall", "id": "call-0", "name": tool, "arguments": args]],
              "api": "openai-completions", "provider": "openai", "model": "fixture", "stopReason": "toolUse", "timestamp": 1,
              "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                        "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

private var expenseArgs: [String: Any] { ["merchant": "Ichiran", "amount": "1200", "currency": "JPY", "payer": "me", "place": ["name": "Ichiran", "ref": 1]] }

private func propose(_ store: LedgerStore, places: Any?) throws -> Message {
    let conversation = try store.openConversation(ledgerId: store.createLedger(name: "Osaka", currency: "JPY", myName: "me").ledger.id).id
    let run = try store.beginAgentRun(conversationId: conversation, text: "就在这家吃了 1200").run.id
    try store.checkpointAgentMessage(conversationId: conversation, runId: run, id: "\(run):1", payload: assistant(tool: "propose_expense", args: expenseArgs))
    var outcome: [String: Any] = ["kind": "proposal", "targetLedgerId": NSNull()]
    if let places { outcome["places"] = places }
    _ = try store.harnessCommitToolExecution(["conversationId": conversation.description, "runId": run.description, "assistantMessageId": "\(run):1",
                                              "toolCallId": "call-0", "name": "propose_expense", "arguments": try json(expenseArgs), "outcome": outcome])
    return try #require(try store.writer.read { try Message.filter(Column("agentRunId") == run.description && Column("kind") == "proposal").fetchOne($0) })
}

@Test func aProposalKeepsTheApplePlaceTheHarnessResolved() throws {
    let store = try LedgerStore.inMemory()
    let card = try propose(store, places: ["place": ["provider": "apple", "placeId": "apple-1", "name": "Ichiran", "address": "道頓堀 1",
                                                     "latitude": 34.668, "longitude": 135.501]])
    let place = try #require(card.resolvedPlace("place"))
    #expect(place.candidate == Candidate(name: "Ichiran", address: "道頓堀 1", latitude: 34.668, longitude: 135.501, providerId: "apple-1", provider: "apple"))
    #expect(place.googleId == nil)
    #expect(card.resolvedPlace("plans/0/place") == nil)
}

@Test func aGooglePlaceKeepsOnlyItsIdAndTheSearchCentre() throws {
    let store = try LedgerStore.inMemory()
    let card = try propose(store, places: ["place": ["provider": "google", "placeId": "G3", "near": ["latitude": 34.67, "longitude": 135.5]]])
    let place = try #require(card.resolvedPlace("place"))
    #expect(place.candidate == nil)
    #expect(place.googleId == "G3")
    #expect(place.near == ResolvedPlace.Point(latitude: 34.67, longitude: 135.5))
}

@Test func aProposalWithoutRefsHasNoResolvedPlaces() throws {
    let store = try LedgerStore.inMemory()
    #expect(try propose(store, places: nil).resolvedPlaces == nil)
}

@Test func malformedResolvedPlacesAreRefused() throws {
    #expect(throws: AgentStoreError.invalidMessage(.resolvedPlaces)) {
        _ = try propose(try LedgerStore.inMemory(), places: ["place": ["provider": "apple", "name": "x"]])
    }
    #expect(throws: AgentStoreError.invalidMessage(.resolvedPlaces)) {
        _ = try propose(try LedgerStore.inMemory(), places: ["place": ["provider": "osm", "placeId": "1", "near": ["latitude": 1, "longitude": 1]]])
    }
}

private func askCard(_ store: LedgerStore, _ conversation: EntityID) throws -> Message {
    let ask = try store.beginAgentRun(conversationId: conversation, text: "记录一下我现在在哪").run.id
    let args: [String: Any] = ["question": "你现在在哪？", "refs": [1, 2]]
    try store.checkpointAgentMessage(conversationId: conversation, runId: ask, id: "\(ask):1", payload: assistant(tool: "ask_place", args: args))
    let card = #"{"center":{"latitude":35.0037,"longitude":135.7788},"places":[{"distanceM":40,"latitude":35.004,"longitude":135.779,"name":"% Arabica","placeId":"A","ref":1},{"distanceM":90,"latitude":35.0045,"longitude":135.78,"name":"Yasaka","placeId":"B","ref":2}],"question":"你现在在哪？","scene":"place"}"#
    let execution = try store.commitAgentTool(conversationId: conversation, runId: ask, assistantMessageId: "\(ask):1", toolCallId: "call-0",
                                              name: "ask_place", arguments: try json(args), outcome: .nearby(#"{"status":"shown"}"#, card))
    try store.checkpointAgentMessage(conversationId: conversation, runId: ask, id: "\(ask):2", payload: execution.resultJSON)
    try store.finishAgentRun(conversationId: conversation, runId: ask, status: .complete)
    return try #require(try store.writer.read { try Message.filter(Column("agentRunId") == ask.description && Column("kind") == "choice").fetchOne($0) })
}

private func refs(_ store: LedgerStore, _ runId: EntityID) throws -> (base: Int, card: Int, earlier: [[String: Any]]) {
    let wire = try #require(try JSONSerialization.jsonObject(with: store.placeRefs(runId: runId)) as? [String: Any])
    return (try #require(wire["base"] as? Int), try #require(wire["card"] as? Int), try #require(wire["earlier"] as? [[String: Any]]))
}

@Test func eachMessageNumbersFromItsOwnBaseAndCarriesTheCardPlacesBeforeIt() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(ledgerId: store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger.id).id
    let choice = try askCard(store, conversation)
    let arabica = Candidate(name: "% Arabica", address: "星野町 87-5", latitude: 35.004, longitude: 135.779, providerId: "A", provider: "apple")
    let answer = try ChoiceAnswer(messageId: choice.id, scene: .place, values: ["A"], label: "% Arabica", place: arabica, ref: 1)
    let picked = try store.beginAgentRun(conversationId: conversation, text: "我在这里", answer: answer)
    let (base, card, earlier) = try refs(store, picked.run.id)
    #expect(base == 2000)
    #expect(card == 3)
    #expect(earlier.map { $0["ref"] as? Int } == [1, 2])
    #expect(earlier[0]["placeId"] as? String == "A" && earlier[0]["provider"] as? String == "apple" && earlier[0]["latitude"] as? Double == 35.004)
    let user = try #require(try store.writer.read { try Message.fetchOne($0, key: picked.run.userMessageId.description) })
    #expect(try MessageAttachments.decode(user.payload).modelTexts.joined().contains("Its ref is 1."))
}

@Test func aPlacePickedOnTheMapTakesTheFirstRefOfItsMessage() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(ledgerId: store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger.id).id
    let choice = try askCard(store, conversation)
    let pin = Candidate(name: "Dropped pin", latitude: 35.01, longitude: 135.77)
    let picked = try store.beginAgentRun(conversationId: conversation, text: "在这", answer: try ChoiceAnswer(messageId: choice.id, scene: .place, values: ["35.01,135.77"],
                                                                                                         label: "Dropped pin", place: pin))
    let (base, _, earlier) = try refs(store, picked.run.id)
    #expect(base == 2000)
    #expect(earlier.map { $0["ref"] as? Int } == [1, 2, 2001])
    #expect(earlier.last?["name"] as? String == "Dropped pin")
}

@Test func aGoogleSearchCardKeepsOnlyIdsAndTheSearchCentre() {
    let card = #"{"status":"ok","backend":"lite","eligible":[1001],"center":{"latitude":34.67,"longitude":135.5},"places":[{"ref":1001,"placeId":"G1","name":"Google Cafe","latitude":34.6,"longitude":135.4},{"ref":1002,"placeId":"G2","name":"Far","latitude":34.7,"longitude":135.6}]}"#
    let places = LedgerStore.cardPlaces(card)
    #expect(places.count == 1)
    #expect(places[0]["ref"] as? Int == 1001 && places[0]["placeId"] as? String == "G1" && places[0]["name"] == nil)
    #expect((places[0]["near"] as? [String: Double]) == ["latitude": 34.67, "longitude": 135.5])
    #expect(LedgerStore.cardPlaces(#"{"status":"ok","backend":"lite","places":[{"ref":1,"placeId":"G1"}]}"#).isEmpty)
}
