import LedgerDomain
import Testing

@Test func aBlankTripMissesItsNameAndBothDates() {
    let missing = NewLedgerForm.missing(name: " ", isTrip: true, hasStart: false, hasEnd: false, needsMyName: false, myName: "")
    #expect(missing == ["名称", "出发日期", "回来日期"])
    #expect(NewLedgerForm.summary(missing) == "还差：名称、日期")
}

@Test func aTripWithOnlyADepartureStillMissesTheDate() {
    let missing = NewLedgerForm.missing(name: "冲绳", isTrip: true, hasStart: true, hasEnd: false, needsMyName: true, myName: "")
    #expect(missing == ["回来日期", "你的名字"])
    #expect(NewLedgerForm.summary(missing) == "还差：日期、你的名字")
}

@Test func aLedgerNeverAsksForDates() {
    #expect(NewLedgerForm.missing(name: "", isTrip: false, hasStart: false, hasEnd: false, needsMyName: true, myName: "") == ["名称", "你的名字"])
    #expect(NewLedgerForm.missing(name: "702 合租", isTrip: false, hasStart: false, hasEnd: false, needsMyName: false, myName: "").isEmpty)
}

@Test func aCompleteFormHasNoSummary() {
    let missing = NewLedgerForm.missing(name: "冲绳", isTrip: true, hasStart: true, hasEnd: true, needsMyName: true, myName: "小林")
    #expect(missing.isEmpty)
    #expect(NewLedgerForm.summary(missing) == nil)
}

@Test func theSpanCountsDaysAndNights() {
    #expect(NewLedgerForm.span(startsOn: "2026-11-01", endsOn: "2026-11-05") == "5 天 4 晚")
    #expect(NewLedgerForm.span(startsOn: "2026-11-01", endsOn: "2026-11-01") == "1 天")
    #expect(NewLedgerForm.span(startsOn: "2026-10-30", endsOn: "2026-11-02") == "4 天 3 晚")
    #expect(NewLedgerForm.span(startsOn: "2026-11-05", endsOn: "2026-11-01") == nil)
}
