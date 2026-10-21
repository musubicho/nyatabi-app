import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private let ledger = EntityID(rawValue: 77)
private let pollId = EntityID(rawValue: 601)

private func row(kind: String, extra: String = #""poll":null"#) -> String {
    #"{"id":"601","ordinal":3,"seq":4,"senderUserId":null,"senderDeviceId":"9","senderParticipantId":"p1","senderName":"Rin","kind":"\#(kind)","body":"Dinner?","mentions":[],"replyTo":null,"images":[],"location":null,"agent":null,"card":null,"cardState":null,"resolvedBy":null,"reactions":{},"createdAt":1000,"editedAt":null,"deletedAt":null,\#(extra)}"#
}

private let pollJSON = #"""
"poll":{"question":"Dinner?","multi":true,"closesAt":1792340000000,"owner":"p1","options":[{"id":"o1","text":"Ramen","addedBy":"p1"},{"id":"o2","place":{"provider":"google","placeId":"ChIJ1"},"addedBy":"agent"}],"votes":{"o1":["p1","p2"]},"proxies":{"p3":"p1"},"removed":["o3"],"status":"closed","closedAt":1792339000000,"result":{"winners":["o1"],"picked":null,"pickedBy":null,"random":false},"reminded":true}
"""#

private func decodeRows(_ rows: String) throws -> [GroupMessage] {
    guard case let .group(_, _, messages, _)? = try SyncInbound.decode(#"{"type":"group","ledgerId":"77","prevSeq":0,"messages":[\#(rows)]}"#) else {
        Issue.record("no group frame")
        return []
    }
    return messages
}

private func object(_ message: SyncOutbound) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(message.encoded().utf8)) as? [String: Any])
}

private let samplePoll = GroupPoll(
    question: "Dinner?", multi: true, closesAt: Date(timeIntervalSince1970: 1_792_340_000), owner: "p1",
    options: [.init(id: "o1", text: "Ramen", addedBy: "p1"), .init(id: "o2", place: .init(provider: "google", placeId: "ChIJ1"), addedBy: "agent")],
    votes: ["o1": ["p1", "p2"]], proxies: ["p3": "p1"], removed: ["o3"], status: .closed, closedAt: Date(timeIntervalSince1970: 1_792_339_000),
    result: .init(winners: ["o1"], picked: nil, pickedBy: nil, random: false), reminded: true)

@Test func decodesAPollRowWithItsOptionsVotesAndResult() throws {
    let message = try #require(try decodeRows(row(kind: "poll", extra: pollJSON)).first)
    #expect(message.kind == .poll)
    #expect(message.poll == samplePoll)
    #expect(message.poll?.voters(of: "o1") == ["p1", "p2"])
    #expect(message.poll?.choice(of: "p2") == ["o1"])
    #expect(message.poll?.winner == "o1")
}

@Test func keepsARecalledPollWithoutItsData() throws {
    let message = try #require(try decodeRows(row(kind: "poll")).first)
    #expect(message.kind == .poll && message.poll == nil)
}

@Test func decodesAMessageKindItDoesNotKnowInsteadOfDroppingTheConnection() throws {
    let rows = try decodeRows([row(kind: "sticker"), row(kind: "text").replacingOccurrences(of: #""id":"601""#, with: #""id":"602""#)].joined(separator: ","))
    #expect(rows.map(\.kind) == [.unsupported, .text])
}

@Test func announcesPollsInTheHello() throws {
    let hello = try object(.hello(ledgers: [], chatCursor: 0))
    #expect(hello["features"] as? [String] == ["groupPoll", "weatherCard"])
}

@Test func encodesAPollSendWithItsOptions() throws {
    let draft = GroupDraft(id: pollId, ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [], participantId: "p1", senderName: "Rin", createdAt: Date(),
                           kind: .poll, poll: GroupPollDraft(question: "Dinner?", multi: false, closesInMinutes: 45, options: ["Ramen", "Sushi"]))
    let frame = try object(.groupSend(msgId: "m", draft: draft, context: GroupRequestContext(locale: "en-US", timeZone: "Asia/Tokyo")))
    let message = try #require(frame["message"] as? [String: Any])
    #expect(message["kind"] as? String == "poll")
    let poll = try #require(message["poll"] as? [String: Any])
    #expect(poll["question"] as? String == "Dinner?" && poll["multi"] as? Bool == false && poll["closesInMinutes"] as? Int == 45)
    #expect((poll["options"] as? [[String: String]])?.map { $0["text"] } == ["Ramen", "Sushi"])
}

@Test func encodesThePollFrames() throws {
    let vote = try object(.groupPollVote(msgId: "v", ledgerId: ledger, id: pollId, participantId: "p1", optionIds: ["o1", "o2"], as: "p3"))
    #expect(vote["type"] as? String == "group.poll.vote" && vote["optionIds"] as? [String] == ["o1", "o2"] && vote["as"] as? String == "p3" && vote["id"] as? String == "601")
    let mine = try object(.groupPollVote(msgId: "v", ledgerId: ledger, id: pollId, participantId: "p1", optionIds: [], as: nil))
    #expect(mine["as"] == nil && mine["optionIds"] as? [String] == [])
    let add = try object(.groupPollAddOption(msgId: "a", ledgerId: ledger, id: pollId, participantId: "p2", text: "Curry"))
    #expect(add["type"] as? String == "group.poll.addOption" && (add["option"] as? [String: String]) == ["text": "Curry"])
    let remove = try object(.groupPollRemoveOption(msgId: "r", ledgerId: ledger, id: pollId, participantId: "p1", optionId: "o2"))
    #expect(remove["type"] as? String == "group.poll.removeOption" && remove["optionId"] as? String == "o2")
    let pick = try object(.groupPollPick(msgId: "p", ledgerId: ledger, id: pollId, participantId: "p1", optionId: "random"))
    #expect(pick["type"] as? String == "group.poll.pick" && pick["optionId"] as? String == "random")
    let enrich = try object(.groupPollEnrich(msgId: "e", ledgerId: ledger, id: pollId, participantId: "p1", context: GroupRequestContext(locale: "ja-JP", timeZone: "Asia/Tokyo")))
    #expect(enrich["type"] as? String == "group.poll.enrich" && enrich["locale"] as? String == "ja-JP" && enrich["participantId"] as? String == "p1")
}

@Test func storesAndReadsBackAPoll() throws {
    let store = try GroupStore.inMemory()
    let message = try #require(try decodeRows(row(kind: "poll", extra: pollJSON)).first)
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message])
    #expect(try store.message(id: pollId)?.poll == samplePoll)
}

@Test func decodesADecideSuggestion() throws {
    let frame = try SyncInbound.decode(#"{"type":"group.agent.suggest","ledgerId":"77","suggestionId":"901","intent":"decide","triggerId":"501","expiresAt":1790000600000}"#)
    guard case let .groupAgentSuggest(suggestion)? = frame else { Issue.record("no suggestion"); return }
    #expect(suggestion.intent == .decide)
}

@Test func sendsAndReadsBackAnApplePlacePinnedToAnOption() throws {
    let ichiran = GroupPoint(lat: 35.6595, lng: 139.7005, name: "Ichiran Shibuya", address: "Udagawa 13", providerId: "I1", provider: "apple")
    let draft = GroupDraft(id: pollId, ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [], participantId: "p1", senderName: "Rin", createdAt: Date(),
                           kind: .poll, poll: GroupPollDraft(question: "Dinner?", multi: false, closesInMinutes: 30,
                                                             options: [.init(text: "Ichiran", point: ichiran), .init(text: "Curry")]))
    let frame = try object(.groupSend(msgId: "m", draft: draft, context: GroupRequestContext(locale: "en-US", timeZone: "Asia/Tokyo")))
    let options = try #require(((frame["message"] as? [String: Any])?["poll"] as? [String: Any])?["options"] as? [[String: Any]])
    #expect(options[0]["text"] as? String == "Ichiran" && options[1]["point"] == nil)
    let point = try #require(options[0]["point"] as? [String: Any])
    #expect(point["lat"] as? Double == 35.6595 && point["name"] as? String == "Ichiran Shibuya" && point["provider"] as? String == "apple")

    let json = #""poll":{"question":"Dinner?","multi":false,"closesAt":1792400000000,"owner":"p1","options":[{"id":"o1","text":"Ichiran","point":{"lat":35.6595,"lng":139.7005,"name":"Ichiran Shibuya","provider":"apple","providerId":"I1"},"addedBy":"p1"},{"id":"o2","text":"Curry","addedBy":"p1"}],"votes":{},"proxies":{},"removed":[],"status":"open","closedAt":null,"result":null,"reminded":false}"#
    let poll = try #require(try decodeRows(row(kind: "poll", extra: json)).first?.poll)
    #expect(poll.options[0].point == GroupPoint(lat: 35.6595, lng: 139.7005, name: "Ichiran Shibuya", providerId: "I1", provider: "apple"))
    #expect(poll.options[1].point == nil)
}
