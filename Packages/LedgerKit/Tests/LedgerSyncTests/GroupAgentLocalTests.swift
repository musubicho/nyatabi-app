import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private let ledger = EntityID(rawValue: 77)

private func object(_ message: SyncOutbound) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(message.encoded().utf8)) as? [String: Any])
}

private func message(_ id: Int64, kind: GroupMessage.Kind = .text, body: String = "", sender: String = "p1", at seconds: Double = 0) -> GroupMessage {
    GroupMessage(id: EntityID(rawValue: id), ledgerId: ledger, ordinal: id, seq: id, senderUserId: sender == "agent" ? nil : "u1", senderDeviceId: EntityID(rawValue: 1),
                 senderParticipantId: sender, senderName: sender == "agent" ? "Musubi" : "Rin", kind: kind, body: body, mentions: [], replyTo: nil,
                 images: [], reactions: [:], createdAt: Date(timeIntervalSince1970: seconds), editedAt: nil, deletedAt: nil)
}

@Test func announcesLocalGroupAgentRunsInTheHello() throws {
    let hello = try object(.hello(ledgers: [], chatCursor: 0))
    #expect(hello["features"] as? [String] == ["groupPoll", "weatherCard", "localGroupAgent"])
}

@Test func postsTheHarnessRowsAndMovesPollPlacesToThePollBeingEnriched() throws {
    let reply = Data(#"""
    [{"id":"11","kind":"text","body":"Here you go"},
     {"id":"12","kind":"agentCard","card":{"kind":"proposal","tool":"propose_expense","payload":"{}","targetLedgerId":null}},
     {"id":"13","kind":"pollPlaces","placeIds":["g1","g2"]}]
    """#.utf8)
    let post = try GroupAgentPost(ledgerId: ledger, runId: EntityID(rawValue: 900), triggerId: EntityID(rawValue: 501), reply: reply, enriching: EntityID(rawValue: 601))
    let frame = try object(.groupAgentPost(msgId: "m", post: post))
    #expect(frame["type"] as? String == "group.agent.post" && frame["msgId"] as? String == "m")
    #expect(frame["ledgerId"] as? String == "77" && frame["runId"] as? String == "900" && frame["triggerId"] as? String == "501")
    let rows = try #require(frame["rows"] as? [[String: Any]])
    #expect(rows.map { $0["id"] as? String } == ["11", "12"])
    #expect(rows[0] as NSDictionary == ["id": "11", "kind": "text", "body": "Here you go"])
    #expect((rows[1]["card"] as? [String: Any])?["tool"] as? String == "propose_expense")
    #expect(frame["pollPlaces"] as? NSDictionary == ["pollId": "601", "placeIds": ["g1", "g2"]])

    let mention = try GroupAgentPost(ledgerId: ledger, runId: EntityID(rawValue: 900), triggerId: EntityID(rawValue: 501), reply: reply, enriching: nil)
    #expect(try object(.groupAgentPost(msgId: "m", post: mention))["pollPlaces"] == nil)
    let empty = try GroupAgentPost(ledgerId: ledger, runId: EntityID(rawValue: 900), triggerId: EntityID(rawValue: 501), reply: Data("[]".utf8), enriching: nil)
    #expect(empty.isEmpty && !post.isEmpty)
}

@Test func encodesTheTypingOfALocalRun() throws {
    let typing = try object(.groupAgentTyping(ledgerId: ledger, participantId: "p1", on: true))
    #expect(typing as NSDictionary == ["type": "group.agent.typing", "ledgerId": "77", "participantId": "p1", "on": true])
}

@Test func mapsTheGroupHistoryToTheCapsuleTranscript() throws {
    var card = message(2, kind: .agentCard, sender: "agent", at: 2)
    card.card = GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: #"{"merchant":"Ramen"}"#, targetLedgerId: nil)
    card.cardState = .accepted
    card.agent = GroupAgentInfo(invokedBy: "p1", invokedByUserId: "u1", points: 3, triggerId: EntityID(rawValue: 1))
    var poll = message(3, kind: .poll, at: 3)
    poll.poll = GroupPoll(question: "Dinner?", multi: false, closesAt: Date(timeIntervalSince1970: 10), owner: "p1",
                          options: [GroupPoll.Option(id: "o1", text: "Ramen", addedBy: "p1"), GroupPoll.Option(id: "o2", text: "Sushi", addedBy: "p1")],
                          votes: ["o1": ["p1", "p2"]], status: .closed, result: GroupPoll.Result(winners: ["o1"], picked: nil, pickedBy: nil, random: false))
    var recalled = message(4, body: "oops", at: 4)
    recalled.deletedAt = Date()
    var place = message(5, kind: .location, at: 5)
    place.location = .point(GroupPoint(lat: 35, lng: 135, name: "Kyoto Station"))
    var trigger = message(6, body: "@Musubi split it", at: 6)
    trigger.mentions = [GroupMessage.agentParticipantId]
    let later = message(7, body: "after", at: 7)

    let mapped = try GroupAgentCapsule.transcript([message(1, body: "hi", at: 1), card, poll, recalled, place, trigger, later], triggerId: trigger.id, limit: 3)
    #expect(mapped.map { $0["id"] as? String } == ["2", "3", "5", "6"])
    #expect(mapped[0]["isAgent"] as? Bool == true && mapped[0]["invokedBy"] as? String == "p1")
    #expect(mapped[0]["card"] as? NSDictionary == ["kind": "proposal", "state": "accepted", "payload": #"{"merchant":"Ramen"}"#])
    let summary = try #require(mapped[1]["poll"] as? [String: Any])
    #expect(summary["question"] as? String == "Dinner?" && summary["status"] as? String == "closed" && summary["winner"] as? String == "o1")
    #expect((summary["options"] as? [[String: Any]])?.map { $0["text"] as? String } == ["Ramen", "Sushi"])
    #expect(summary["votes"] as? NSDictionary == ["o1": ["p1", "p2"]])
    #expect(mapped[2]["location"] as? NSDictionary == ["name": "Kyoto Station"])
    #expect(mapped[3]["mentions"] as? [String] == ["agent"] && mapped[3]["createdAt"] as? Int64 == 6000 && mapped[3]["isAgent"] as? Bool == false)
    #expect(mapped[3]["senderParticipantId"] as? String == "p1" && mapped[3]["senderName"] as? String == "Rin" && mapped[3]["kind"] as? String == "text")
}

@Test func aPollWithATieAndNoPickHasNoWinner() throws {
    var poll = message(3, kind: .poll)
    poll.poll = GroupPoll(question: "Q", multi: false, closesAt: Date(), owner: "p1", options: [GroupPoll.Option(id: "o1", text: "A", addedBy: "p1")],
                          status: .closed, result: GroupPoll.Result(winners: ["o1", "o2"], picked: nil, pickedBy: nil, random: false))
    let mapped = try GroupAgentCapsule.transcript([poll], triggerId: poll.id)
    #expect((mapped[0]["poll"] as? [String: Any])?["winner"] is NSNull)
}
