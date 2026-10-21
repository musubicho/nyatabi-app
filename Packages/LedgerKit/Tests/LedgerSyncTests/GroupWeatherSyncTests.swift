import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private let ledger = EntityID(rawValue: 77)
private let cardId = EntityID(rawValue: 701)

private let weatherRow = #"{"id":"701","ordinal":3,"seq":4,"senderUserId":null,"senderDeviceId":"0","senderParticipantId":"agent","senderName":"饭团","kind":"weatherCard","body":"Rain likely at 古宇利岛 around 14:00.","mentions":[],"replyTo":null,"images":[],"location":null,"agent":null,"card":{"noticeId":"4f6c1d2e-0000-4000-8000-000000000001","planId":"34","alternativeId":"35","planTitle":"古宇利岛","alternativeTitle":"美丽海水族馆","localDate":"2026-10-23","windowStart":1792731600000,"windowEnd":1792742400000,"severity":1,"source":"weatherkit","timeZone":"Asia/Tokyo","planStart":1792731600000,"hours":[{"start":1792728000000,"chance":0.8}]},"cardState":"pending","resolvedBy":null,"reactions":{},"createdAt":1000,"editedAt":null,"deletedAt":null,"poll":null}"#

private let expected = WeatherNotice(id: "4f6c1d2e-0000-4000-8000-000000000001", ledgerId: ledger, planId: EntityID(rawValue: 34), alternativeId: EntityID(rawValue: 35),
                                     planTitle: "古宇利岛", alternativeTitle: "美丽海水族馆", localDate: "2026-10-23",
                                     windowStart: Date(timeIntervalSince1970: 1_792_731_600), windowEnd: Date(timeIntervalSince1970: 1_792_742_400), severity: 1,
                                     timeZone: "Asia/Tokyo", planStart: Date(timeIntervalSince1970: 1_792_731_600), hours: [WeatherHour(start: Date(timeIntervalSince1970: 1_792_728_000), chance: 0.8)])

private func decodeRows(_ rows: String) throws -> [GroupMessage] {
    guard case let .group(_, _, messages, _)? = try SyncInbound.decode(#"{"type":"group","ledgerId":"77","prevSeq":0,"messages":[\#(rows)]}"#) else {
        Issue.record("no group frame")
        return []
    }
    return messages
}

@Test func decodesAWeatherCardFromTheAgentWithoutAgentInfo() throws {
    let message = try #require(try decodeRows(weatherRow).first)
    #expect(message.kind == .weatherCard && message.isAgent && message.agent == nil)
    #expect(message.weather == expected)
    #expect(message.cardState == .pending)
}

@Test func storesAndReadsBackAWeatherCard() throws {
    let store = try GroupStore.inMemory()
    let message = try #require(try decodeRows(weatherRow).first)
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message])
    #expect(try store.message(id: cardId)?.weather == expected)
}

@Test func announcesWeatherCardsInTheHello() throws {
    let hello = try #require(try JSONSerialization.jsonObject(with: Data(SyncOutbound.hello(ledgers: [], chatCursor: 0).encoded().utf8)) as? [String: Any])
    #expect(hello["features"] as? [String] == ["groupPoll", "weatherCard"])
}

@Test func encodesTheWeatherResolveFrame() throws {
    let frame = try #require(try JSONSerialization.jsonObject(with: Data(SyncOutbound.groupWeatherResolve(
        msgId: "w", ledgerId: ledger, id: cardId, participantId: "p1", state: .accepted).encoded().utf8)) as? [String: Any])
    #expect(frame["type"] as? String == "group.weather.resolve" && frame["id"] as? String == "701")
    #expect(frame["participantId"] as? String == "p1" && frame["state"] as? String == "accepted" && frame["ledgerId"] as? String == "77")
}

@Test func aWeatherCardThisAppCannotReadKeepsTheFrame() throws {
    let broken = weatherRow.replacingOccurrences(of: #""planTitle":"古宇利岛","#, with: "").replacingOccurrences(of: #""cardState":"pending""#, with: #""cardState":"expired""#)
    let text = row(id: "702", kind: "text")
    let rows = try decodeRows([broken, text].joined(separator: ","))
    #expect(rows.map(\.kind) == [.weatherCard, .text])
    #expect(rows[0].weather == nil && rows[0].cardState == nil)
}

private func row(id: String, kind: String) -> String {
    #"{"id":"\#(id)","ordinal":4,"seq":5,"senderUserId":null,"senderDeviceId":"9","senderParticipantId":"p1","senderName":"Rin","kind":"\#(kind)","body":"hi","mentions":[],"replyTo":null,"images":[],"location":null,"agent":null,"card":null,"cardState":null,"resolvedBy":null,"reactions":{},"createdAt":1000,"editedAt":null,"deletedAt":null,"poll":null}"#
}
