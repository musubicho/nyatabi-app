import LedgerDomain
import Testing

@Test func aBlankTripMissesItsNameAndBothDates() {
    let missing = NewLedgerForm.missing(name: " ", isTrip: true, hasStart: false, hasEnd: false, needsMyName: false, myName: "")
    #expect(missing == [.name, .start, .end])
    #expect(NewLedgerForm.summary(missing) == "Still needed: Name and Dates")
}

@Test func aTripWithOnlyADepartureStillMissesTheDate() {
    let missing = NewLedgerForm.missing(name: "冲绳", isTrip: true, hasStart: true, hasEnd: false, needsMyName: true, myName: "")
    #expect(missing == [.end, .myName])
    #expect(NewLedgerForm.summary(missing) == "Still needed: Dates and Your name")
}

@Test func aLedgerNeverAsksForDates() {
    #expect(NewLedgerForm.missing(name: "", isTrip: false, hasStart: false, hasEnd: false, needsMyName: true, myName: "") == [.name, .myName])
    #expect(NewLedgerForm.missing(name: "702 合租", isTrip: false, hasStart: false, hasEnd: false, needsMyName: false, myName: "").isEmpty)
}

@Test func aCompleteFormHasNoSummary() {
    let missing = NewLedgerForm.missing(name: "冲绳", isTrip: true, hasStart: true, hasEnd: true, needsMyName: true, myName: "小林")
    #expect(missing.isEmpty)
    #expect(NewLedgerForm.summary(missing) == nil)
}

@Test func theSpanCountsDaysAndNights() {
    #expect(NewLedgerForm.span(startsOn: "2026-11-01", endsOn: "2026-11-05") == "5 days 4 nights")
    #expect(NewLedgerForm.span(startsOn: "2026-11-01", endsOn: "2026-11-01") == "1 day")
    #expect(NewLedgerForm.span(startsOn: "2026-10-30", endsOn: "2026-10-31") == "2 days 1 night")
    #expect(NewLedgerForm.span(startsOn: "2026-11-05", endsOn: "2026-11-01") == nil)
}
