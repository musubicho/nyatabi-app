import Foundation
import LedgerDomain
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tokyo
    return calendar
}
private let now = LocalClock.instant("2026-10-17", "15:30", "Asia/Tokyo")!
private func day(_ date: String, _ time: String = "00:00") -> Date { LocalClock.instant(date, time, "Asia/Tokyo")! }

@Test func lastDayIsARollingWindowEndingNow() {
    #expect(FootprintRange.lastDay.interval(now: now, calendar: calendar) == DateInterval(start: now.addingTimeInterval(-86_400), end: now))
}

@Test func calendarRangesCoverWholeLocalDays() {
    #expect(FootprintRange.today.interval(now: now, calendar: calendar) == DateInterval(start: day("2026-10-17"), end: day("2026-10-18")))
    #expect(FootprintRange.week.interval(now: now, calendar: calendar) == DateInterval(start: day("2026-10-11"), end: day("2026-10-18")))
    #expect(FootprintRange.month.interval(now: now, calendar: calendar) == DateInterval(start: day("2026-09-18"), end: day("2026-10-18")))
    #expect(FootprintRange.year.interval(now: now, calendar: calendar) == DateInterval(start: day("2026-01-01"), end: day("2027-01-01")))
    #expect(FootprintRange.all.interval(now: now, calendar: calendar) == nil)
}

@Test func onlyRangesUpToAMonthDrawTheTrack() {
    #expect(FootprintRange.lastDay.showsTrack(now: now, calendar: calendar))
    #expect(FootprintRange.month.showsTrack(now: now, calendar: calendar))
    #expect(!FootprintRange.year.showsTrack(now: now, calendar: calendar))
    #expect(!FootprintRange.all.showsTrack(now: now, calendar: calendar))
    #expect(!FootprintRange.custom(DateInterval(start: day("2026-08-01"), end: day("2026-09-15"))).showsTrack(now: now, calendar: calendar))
}

@Test func aLedgerBecomesOneTripCoveringAllItsSpans() {
    let spans = [
        FootprintTripSpan(id: "a", name: "Osaka", interval: DateInterval(start: day("2026-10-14"), end: day("2026-10-19"))),
        FootprintTripSpan(id: "a", name: "Osaka", interval: DateInterval(start: day("2026-10-13", "18:00"), end: day("2026-10-14", "09:00"))),
        FootprintTripSpan(id: "b", name: "Kanazawa", interval: DateInterval(start: day("2026-07-01"), end: day("2026-07-05"))),
    ]
    let trips = FootprintTrip.collect(spans, now: now) { _ in true }
    #expect(trips.map(\.name) == ["Osaka", "Kanazawa"])
    #expect(trips[0].interval == DateInterval(start: day("2026-10-13", "18:00"), end: now))
}

@Test func futureAndEmptyTripsAreLeftOut() {
    let spans = [
        FootprintTripSpan(id: "future", name: "Hokkaido", interval: DateInterval(start: day("2026-12-01"), end: day("2026-12-05"))),
        FootprintTripSpan(id: "empty", name: "Okinawa", interval: DateInterval(start: day("2026-05-01"), end: day("2026-05-03"))),
        FootprintTripSpan(id: "kept", name: "Kyoto", interval: DateInterval(start: day("2026-03-01"), end: day("2026-03-03"))),
    ]
    let trips = FootprintTrip.collect(spans, now: now) { $0.start != day("2026-05-01") }
    #expect(trips.map(\.name) == ["Kyoto"])
}

@Test func tripsFoldIntoOneChipAfterThree() {
    func trips(_ count: Int) -> [FootprintTrip] {
        (0..<count).map { FootprintTrip(id: "\($0)", name: "T\($0)", interval: DateInterval(start: day("2026-0\($0 + 1)-01"), duration: 86_400)) }
    }
    let few = FootprintRangeChip.chips(trips: trips(3))
    #expect(few.first == .range(.lastDay))
    #expect(few.last == .custom)
    #expect(few.filter { if case .range(.trip) = $0 { true } else { false } }.count == 3)
    let many = FootprintRangeChip.chips(trips: trips(4))
    #expect(many.contains(.trips(4)))
    #expect(!many.contains { if case .range(.trip) = $0 { true } else { false } })
}

@Test func tripMenuKeepsTheTwoNewestYearsUpFront() {
    let trips = ["2026-10-14", "2026-07-01", "2025-08-03", "2024-03-10", "2023-01-02"].enumerated().map { index, date in
        FootprintTrip(id: "\(index)", name: date, interval: DateInterval(start: day(date), duration: 86_400))
    }
    let groups = FootprintTrip.yearGroups(trips, calendar: calendar)
    #expect(groups.recent.map(\.year) == [2026, 2025])
    #expect(groups.recent[0].trips.count == 2)
    #expect(groups.earlier.map(\.year) == [2024, 2023])
}

@Test func visitDaysAreKeptWhenTheLocalDayTouchesTheRange() {
    let visit = FootprintVisit(id: "v", startedAt: day("2026-10-15", "22:00"), endedAt: day("2026-10-16", "10:00"), center: GeoPoint(latitude: 35, longitude: 135.7),
                               hasStay: true, timeZoneIdentifier: "Asia/Tokyo")
    #expect(visit.dates(in: nil) == ["2026-10-15", "2026-10-16"])
    #expect(visit.dates(in: DateInterval(start: day("2026-10-16"), end: day("2026-10-17"))) == ["2026-10-16"])
    #expect(visit.dates(in: DateInterval(start: day("2026-10-15", "23:00"), end: day("2026-10-16", "01:00"))) == ["2026-10-15", "2026-10-16"])
    #expect(visit.dates(in: DateInterval(start: day("2026-10-18"), end: day("2026-10-19"))).isEmpty)
}

@Test func aRunningTripStaysSelectedWhenItsEndMovesOn() {
    let before = FootprintTrip(id: "a", name: "Osaka", interval: DateInterval(start: day("2026-10-14"), end: day("2026-10-17", "09:00")))
    let after = FootprintTrip(id: "a", name: "Osaka", interval: DateInterval(start: day("2026-10-14"), end: day("2026-10-17", "15:00")))
    #expect(FootprintRange.trip(before) == .trip(after))
    let refreshed = FootprintRange.trip(before).refreshed(with: [after])
    #expect(refreshed.interval(now: now, calendar: calendar) == after.interval)
    #expect(FootprintRange.week.refreshed(with: [after]) == .week)
}
