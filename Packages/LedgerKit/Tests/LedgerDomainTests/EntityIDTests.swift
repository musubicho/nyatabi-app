import Foundation
@testable import LedgerDomain
import Testing

private let epoch = EntityID.epochMs

@Test func entityIDPacksMillisecondsAboveTwentyTwoRandomBits() {
    var generator = EntityIDGenerator()
    let id = generator.next(nowMs: epoch + 1_000, random: 5)
    #expect(id.rawValue == (1_000 << 22) | 5)
    #expect(id.timestamp == Date(timeIntervalSince1970: Double(epoch + 1_000) / 1000))
}

@Test func entityIDsStrictlyIncreaseWithinOneMillisecondAndAcrossClockRollback() {
    var generator = EntityIDGenerator()
    let first = generator.next(nowMs: epoch + 50, random: 900)
    let second = generator.next(nowMs: epoch + 50, random: 3)
    let third = generator.next(nowMs: epoch + 10, random: 0)
    #expect(first < second && second < third)
    #expect(second.rawValue == first.rawValue + 1)
}

@Test func entityIDLowBitsOverflowIntoTheNextMillisecond() {
    var generator = EntityIDGenerator()
    let last = generator.next(nowMs: epoch + 7, random: (1 << 22) - 1)
    let next = generator.next(nowMs: epoch + 7, random: 0)
    #expect(next.rawValue == last.rawValue + 1)
    #expect(next.rawValue >> 22 == 8)
}

@Test func entityIDsFromTheSharedGeneratorAreUniqueAndOrdered() {
    let ids = (0..<20_000).map { _ in EntityID() }
    #expect(Set(ids).count == ids.count)
    #expect(ids == ids.sorted())
    #expect(abs(ids[0].timestamp.timeIntervalSinceNow) < 5)
}

@Test func entityIDRoundTripsAsDecimalStringAndAcceptsJSONNumbers() throws {
    let id = EntityID(rawValue: 7_000_000_000_123)
    #expect(id.description == "7000000000123")
    #expect(EntityID("7000000000123") == id)
    #expect(EntityID("+7") == nil && EntityID("-7") == nil && EntityID("7a") == nil && EntityID("") == nil)
    #expect(EntityID("99999999999999999999") == nil)

    struct Box: Codable, Equatable { var id: EntityID }
    let json = try JSONEncoder().encode(Box(id: id))
    #expect(String(decoding: json, as: UTF8.self) == #"{"id":"7000000000123"}"#)
    #expect(try JSONDecoder().decode(Box.self, from: Data(#"{"id":7000000000123}"#.utf8)) == Box(id: id))
}
