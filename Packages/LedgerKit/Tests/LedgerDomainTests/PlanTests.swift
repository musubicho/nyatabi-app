import Foundation
import LedgerDomain
import Testing

private let ledgerId = EntityID()

private func draft(_ kind: PlanKind = .sight, title: String = "浅草寺", startDate: String? = "2026-12-16", startTime: String? = "09:00",
                   endDate: String? = nil, endTime: String? = nil, timeZone: String? = nil, endTimeZone: String? = nil) -> PlanDraft {
    PlanDraft(ledgerId: ledgerId, kind: kind, title: title, startDate: startDate, startTime: startTime,
              endDate: endDate, endTime: endTime, timeZone: timeZone, endTimeZone: endTimeZone)
}

@Test func wallClockTimesOrderByTheirOwnTimeZone() throws {
    let shanghai = draft(.flight, startTime: "09:20", timeZone: "Asia/Shanghai")
    let tokyo = draft(startTime: "10:00")
    let departs = try #require(shanghai.startInstant(defaultTimeZone: "Asia/Tokyo"))
    let opens = try #require(tokyo.startInstant(defaultTimeZone: "Asia/Tokyo"))
    #expect(opens < departs)
    #expect(departs == Date(timeIntervalSince1970: 1_797_379_200 + 3_600 + 20 * 60))
}

@Test func endTimeZoneFallsBackToStartTimeZone() throws {
    let plan = draft(endDate: "2026-12-16", endTime: "11:00", timeZone: "Asia/Shanghai")
    let start = try #require(plan.startInstant(defaultTimeZone: "Asia/Tokyo"))
    let end = try #require(plan.endInstant(defaultTimeZone: "Asia/Tokyo"))
    #expect(end.timeIntervalSince(start) == 2 * 3_600)
}

@Test func untimedPlanHasNoInstant() {
    #expect(draft(startTime: nil).startInstant(defaultTimeZone: "Asia/Tokyo") == nil)
    #expect(draft(startDate: nil, startTime: nil).startInstant(defaultTimeZone: "Asia/Tokyo") == nil)
}

@Test func postponingCarriesPastMidnightForStartAndEnd() {
    let late = draft(.meal, startTime: "23:30", endDate: "2026-12-16", endTime: "23:50").postponed(minutes: 60)
    #expect(late.startDate == "2026-12-17")
    #expect(late.startTime == "00:30")
    #expect(late.endDate == "2026-12-17")
    #expect(late.endTime == "00:50")
}

@Test func movingToAnotherDayKeepsTheSpan() {
    let stay = draft(.lodging, startDate: "2026-12-15", startTime: "15:00", endDate: "2026-12-18", endTime: "11:00").moved(to: "2026-12-18")
    #expect(stay.startDate == "2026-12-18")
    #expect(stay.endDate == "2026-12-21")
    #expect(stay.startTime == "15:00")
}

@Test func becomingAnIdeaClearsTheSchedule() {
    let idea = draft(endDate: "2026-12-16", endTime: "11:00", timeZone: "Asia/Tokyo").asIdea()
    #expect(idea.startDate == nil && idea.startTime == nil && idea.endDate == nil && idea.endTime == nil)
    #expect(idea.timeZone == nil && idea.endTimeZone == nil)
    #expect(idea.title == "浅草寺")
}

@Test func validationTrimsTitleAndRejectsBlank() throws {
    #expect(try draft(title: "  浅草寺 ").validated(defaultTimeZone: "Asia/Tokyo").title == "浅草寺")
    #expect(throws: PlanError.emptyTitle) { try draft(title: "  ").validated(defaultTimeZone: "Asia/Tokyo") }
}

@Test func validationRejectsMalformedSchedule() {
    #expect(throws: PlanError.invalidDate) { try draft(startDate: "2026-13-01").validated(defaultTimeZone: "Asia/Tokyo") }
    #expect(throws: PlanError.invalidTime) { try draft(startTime: "9:00").validated(defaultTimeZone: "Asia/Tokyo") }
    #expect(throws: PlanError.invalidTimeZone) { try draft(timeZone: "Mars/Base").validated(defaultTimeZone: "Asia/Tokyo") }
    #expect(throws: PlanError.missingStartDate) { try draft(startDate: nil).validated(defaultTimeZone: "Asia/Tokyo") }
    #expect(throws: PlanError.missingStartDate) { try draft(startDate: nil, startTime: nil, endDate: "2026-12-17").validated(defaultTimeZone: "Asia/Tokyo") }
}

@Test func validationRejectsEndBeforeStartAcrossTimeZones() throws {
    let flight = draft(.flight, startTime: "09:20", endDate: "2026-12-16", endTime: "13:10", timeZone: "Asia/Shanghai", endTimeZone: "Asia/Tokyo")
    #expect(try flight.validated(defaultTimeZone: "Asia/Tokyo").endTime == "13:10")
    var early = flight
    early.endTime = "10:00"
    #expect(throws: PlanError.endBeforeStart) { try early.validated(defaultTimeZone: "Asia/Tokyo") }
}

@Test func lodgingNeedsAtLeastOneNight() {
    #expect(throws: PlanError.endBeforeStart) {
        try draft(.lodging, startTime: "15:00", endDate: "2026-12-16", endTime: "20:00").validated(defaultTimeZone: "Asia/Tokyo")
    }
}

@Test func aLedgerIsATripOnlyWithBothDates() {
    func ledger(_ startsOn: String?, _ endsOn: String?) -> Ledger {
        Ledger(id: EntityID(), name: "x", type: "trip", defaultCurrency: "JPY", settlementCurrency: "JPY", createdAt: .distantPast, updatedAt: .distantPast, startsOn: startsOn, endsOn: endsOn, version: 1, createdBy: EntityID(), updatedBy: EntityID())
    }
    #expect(ledger("2026-09-15", "2026-09-24").isTrip)
    #expect(!ledger("2026-09-15", nil).isTrip)
    #expect(!ledger(nil, "2026-09-24").isTrip)
    #expect(!ledger(nil, nil).isTrip)
}
