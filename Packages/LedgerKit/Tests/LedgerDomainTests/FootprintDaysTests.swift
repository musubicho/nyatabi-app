import Foundation
import LedgerDomain
import Testing

private let zone = TimeZone.gmt

private func stay(_ hour: Double, _ hours: Double, _ scene: FootprintScene, _ role: FootprintRole, latitude: Double = 31) -> FootprintAssessment {
    let point = TrackPoint(at: Date(timeIntervalSince1970: hour * 3_600), latitude: latitude, longitude: 121, accuracy: 10, source: .coarse)
    return FootprintAssessment(fix: FootprintFix(point), center: point.point, scene: scene, role: role, evidence: .stopped, staySeconds: hours * 3_600)
}

@Test func anyTripTimeMakesATripDay() throws {
    let days = FootprintDays.make([stay(1, 5, .everyday, .residence), stay(8, 1, .trip, .temporary)], timeZone: zone)
    let day = try #require(days.first)
    #expect(days.count == 1)
    #expect(day.date == "1970-01-01")
    #expect(day.kind == .trip)
}

@Test func onlyUndeterminedStopsNeedALook() throws {
    let days = FootprintDays.make([
        stay(1, 2, .uncertain, .visit), stay(4, 1, .uncertain, .temporary, latitude: 32), stay(6, 3, .uncertain, .transit), stay(10, 2, .everyday, .routine),
    ], timeZone: zone)
    let day = try #require(days.first)
    #expect(day.kind == .everyday)
    #expect(day.undeterminedStays == 2)
    #expect(day.undeterminedSeconds == 3 * 3_600)
}

@Test func aDayWithOnlyUndeterminedTimeIsUndetermined() throws {
    let day = try #require(FootprintDays.make([stay(1, 2, .uncertain, .visit)], timeZone: zone).first)
    #expect(day.kind == .uncertain)
}

@Test func theDayIsPlacedWhereMostTimeWasSpent() throws {
    let day = try #require(FootprintDays.make([stay(1, 1, .trip, .visit, latitude: 35), stay(3, 6, .trip, .temporary, latitude: 34)], timeZone: zone).first)
    #expect(day.center.latitude == 34)
}

@Test func daysComeNewestFirst() {
    let days = FootprintDays.make([stay(1, 1, .everyday, .routine), stay(30, 1, .everyday, .routine)], timeZone: zone)
    #expect(days.map(\.date) == ["1970-01-02", "1970-01-01"])
}

@Test func changesGroupNeighbouringDaysThatMoveTheSameWay() {
    let before = FootprintDays.make([stay(1, 1, .everyday, .routine), stay(25, 1, .everyday, .routine), stay(49, 1, .uncertain, .visit), stay(73, 1, .trip, .visit)], timeZone: zone)
    let after = FootprintDays.make([stay(1, 1, .trip, .visit), stay(25, 1, .trip, .visit), stay(49, 1, .everyday, .routine), stay(73, 1, .trip, .visit)], timeZone: zone)
    let changes = FootprintDays.changes(from: before, to: after)
    #expect(changes.map(\.dates) == [["1970-01-01", "1970-01-02"], ["1970-01-03"]])
    #expect(changes.map(\.from) == [.everyday, .uncertain])
    #expect(changes.map(\.to) == [.trip, .everyday])
}

@Test func aDayWithoutEarlierResultsIsNotAChange() {
    let after = FootprintDays.make([stay(1, 1, .trip, .visit)], timeZone: zone)
    #expect(FootprintDays.changes(from: [], to: after).isEmpty)
}
