import Foundation
import LedgerDomain
import Testing

private func day(_ value: String) -> Date {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.date(from: value)!
}

private var shanghai: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    return calendar
}

@Test func aTripDayCountsFromTheFirstDayInclusive() {
    #expect(TripDay(startsOn: "2026-09-15", endsOn: "2026-09-24", on: day("2026-09-18 23:30"), calendar: shanghai) == TripDay(index: 4, count: 10))
    #expect(TripDay(startsOn: "2026-09-15", endsOn: "2026-09-15", on: day("2026-09-15 08:00"), calendar: shanghai) == TripDay(index: 1, count: 1))
}

@Test func thereIsNoTripDayOutsideTheRangeOrWithoutBothDates() {
    #expect(TripDay(startsOn: "2026-09-15", endsOn: "2026-09-24", on: day("2026-09-25 00:10"), calendar: shanghai) == nil)
    #expect(TripDay(startsOn: "2026-09-15", endsOn: "2026-09-24", on: day("2026-09-14 23:59"), calendar: shanghai) == nil)
    #expect(TripDay(startsOn: "2026-09-15", endsOn: nil, on: day("2026-09-15 12:00"), calendar: shanghai) == nil)
    #expect(TripDay(startsOn: "bad", endsOn: "2026-09-24", on: day("2026-09-15 12:00"), calendar: shanghai) == nil)
}

@Test func progressClampsBeforeTheStartAndAfterTheEnd() {
    #expect(TripDay.progress(startsOn: "2026-09-15", endsOn: "2026-09-24", on: day("2026-09-30 10:00"), calendar: shanghai) == TripDay(index: 11, count: 10))
    #expect(TripDay.progress(startsOn: "2026-09-15", endsOn: "2026-09-24", on: day("2026-09-01 10:00"), calendar: shanghai) == TripDay(index: 0, count: 10))
    #expect(TripDay.progress(startsOn: "2026-09-15", endsOn: "2026-09-24", on: day("2026-09-18 10:00"), calendar: shanghai) == TripDay(index: 4, count: 10))
    #expect(TripDay.progress(startsOn: nil, endsOn: "2026-09-24", on: day("2026-09-18 10:00"), calendar: shanghai) == nil)
}
