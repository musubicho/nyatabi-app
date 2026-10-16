import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private struct Trip {
    let store: LedgerStore
    let ledger: Ledger
    let me: Participant

    init(startsOn: String = "2026-12-15", endsOn: String = "2026-12-18") throws {
        store = try LedgerStore.inMemory()
        let created = try store.createLedger(name: "东京", currency: "JPY", startsOn: startsOn, endsOn: endsOn, myName: "innei")
        try store.setLedgerTimeZone(id: created.ledger.id, timeZone: "Asia/Tokyo")
        ledger = try store.writer.read { try Ledger.fetchOne($0, key: created.ledger.id.description)! }
        me = created.me
    }

    @discardableResult
    func expense(_ merchant: String, _ local: String, zone: String = "Asia/Tokyo", amount: Int64 = 1000, plan: Plan? = nil) throws -> Expense {
        let (date, time) = (String(local.prefix(10)), String(local.suffix(5)))
        let draft = ExpenseDraft(ledgerId: ledger.id, merchant: merchant, occurredAt: LocalClock.instant(date, time, zone)!, timeZone: zone, currency: "JPY",
                                 lines: [LineDraft(name: merchant, amountMinor: amount, consumers: [ConsumerDraft(me.id)])],
                                 payments: [PaymentDraft(me.id, amountMinor: amount)])
        let expense = try store.createExpense(draft)
        if let plan { try store.setExpensePlan(expenseId: expense.id, planId: plan.id) }
        return expense
    }

    @discardableResult
    func plan(_ kind: PlanKind = .sight, _ title: String, _ date: String? = "2026-12-16", _ time: String? = nil,
              end: (String, String)? = nil, zone: String? = nil) throws -> Plan {
        try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: kind, title: title, startDate: date, startTime: time,
                                       endDate: end?.0, endTime: end?.1, timeZone: zone))
    }

    func journey() throws -> Journey {
        try store.writer.read { db in
            try #require(Journey(ledger: ledger, rows: LedgerStore.fetchLedgerRows(db, ledgerId: ledger.id), plans: LedgerStore.fetchPlans(db, ledgerId: ledger.id)))
        }
    }
}

private func day(_ journey: Journey, _ date: String) throws -> Journey.Day {
    try #require(journey.days.first { $0.date == date })
}

@Test func datelessLedgerHasNoJourney() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "合租", currency: "CNY", myName: "innei")
    #expect(Journey(ledger: ledger, rows: [], plans: []) == nil)
}

@Test func everyTripDayGetsASectionEvenWhenEmpty() throws {
    let journey = try Trip().journey()
    #expect(journey.days.map(\.date) == ["2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18"])
    #expect(journey.days.map(\.tripDay) == [1, 2, 3, 4])
    #expect(journey.days.allSatisfy { $0.items.isEmpty })
}

@Test func untimedPlansLeadThenPlansAndExpensesMixByTime() throws {
    let trip = try Trip()
    let wander = try trip.plan(.other, "逛街")
    let temple = try trip.plan(.sight, "浅草寺", "2026-12-16", "09:00")
    let konbini = try trip.expense("7-Eleven", "2026-12-16 08:10")
    let suica = try trip.expense("Suica", "2026-12-16 15:40")
    #expect(try day(trip.journey(), "2026-12-16").items == [.plan(wander.id, linked: []), .expense(konbini.id), .plan(temple.id, linked: []), .expense(suica.id)])
}

@Test func planTimesSortByTheirOwnTimeZone() throws {
    let trip = try Trip()
    let flight = try trip.plan(.flight, "NH919", "2026-12-16", "09:20", zone: "Asia/Shanghai")
    let breakfast = try trip.expense("早餐", "2026-12-16 10:00")
    #expect(try day(trip.journey(), "2026-12-16").items == [.expense(breakfast.id), .plan(flight.id, linked: [])])
}

@Test func linkedPrepaidExpenseFollowsItsPlanAndCountsThere() throws {
    let trip = try Trip()
    let flight = try trip.plan(.flight, "NH919", "2026-12-15", "09:20")
    let ticket = try trip.expense("机票", "2026-10-03 21:00", amount: 80_000, plan: flight)
    let journey = try trip.journey()
    #expect(!journey.days.contains { $0.date == "2026-10-03" })
    let first = try day(journey, "2026-12-15")
    #expect(first.items == [.plan(flight.id, linked: [ticket.id])])
    #expect(first.totals == [Money(minor: 80_000, currency: "JPY")])
}

@Test func unlinkedExpenseOutsideTheTripGetsItsOwnDay() throws {
    let trip = try Trip()
    let deposit = try trip.expense("定金", "2026-12-01 12:00")
    let journey = try trip.journey()
    #expect(journey.days.first?.date == "2026-12-01")
    #expect(journey.days.first?.tripDay == nil)
    #expect(journey.days.first?.items == [.expense(deposit.id)])
}

@Test func lodgingShowsCheckInNightsAndCheckOut() throws {
    let trip = try Trip()
    let hotel = try trip.plan(.lodging, "Gracery", "2026-12-15", "15:00", end: ("2026-12-18", "11:00"))
    let dinner = try trip.plan(.meal, "焼肉", "2026-12-16", "18:00")
    let journey = try trip.journey()
    #expect(try day(journey, "2026-12-15").items == [.plan(hotel.id, linked: [])])
    #expect(try day(journey, "2026-12-16").items == [.plan(dinner.id, linked: []), .night(hotel.id, index: 2, count: 3)])
    #expect(try day(journey, "2026-12-17").items == [.night(hotel.id, index: 3, count: 3)])
    #expect(try day(journey, "2026-12-18").items == [.checkout(hotel.id)])
}

@Test func deletedPlanReleasesItsExpensesButCanceledKeepsThem() throws {
    let trip = try Trip()
    let dinner = try trip.plan(.meal, "焼肉", "2026-12-16", "18:00")
    let bill = try trip.expense("焼肉", "2026-12-16 19:30", plan: dinner)
    try trip.store.setPlanCanceled(id: dinner.id, true)
    #expect(try day(trip.journey(), "2026-12-16").items == [.plan(dinner.id, linked: [bill.id])])
    try trip.store.deletePlan(id: dinner.id)
    #expect(try day(trip.journey(), "2026-12-16").items == [.expense(bill.id)])
}

@Test func ideasCollectDatelessPlansAndTheirExpensesStayOnTheirDay() throws {
    let trip = try Trip()
    let teamLab = try trip.plan(.sight, "teamLab", nil)
    let ticket = try trip.expense("teamLab 门票", "2026-12-16 10:00", plan: teamLab)
    let journey = try trip.journey()
    #expect(journey.ideas == [teamLab.id])
    #expect(try day(journey, "2026-12-16").items == [.expense(ticket.id)])
}

@Test func linkingRejectsAPlanFromAnotherLedger() throws {
    let trip = try Trip()
    let (other, _) = try trip.store.createLedger(name: "别的", currency: "JPY", startsOn: "2026-12-01", endsOn: "2026-12-02", myName: "innei")
    let foreign = try trip.store.createPlan(PlanDraft(ledgerId: other.id, kind: .meal, title: "x", startDate: "2026-12-01"))
    let expense = try trip.expense("x", "2026-12-16 10:00")
    #expect(throws: PlanError.notFound(.linkedPlan)) { try trip.store.setExpensePlan(expenseId: expense.id, planId: foreign.id) }
    try trip.store.setExpensePlan(expenseId: expense.id, planId: nil)
}

@Test func expenseDraftCarriesItsPlanThroughCreateAndEdit() throws {
    let trip = try Trip()
    let dinner = try trip.plan(.meal, "焼肉", "2026-12-16", "18:00")
    var draft = ExpenseDraft(ledgerId: trip.ledger.id, merchant: "焼肉", occurredAt: LocalClock.instant("2026-12-16", "19:30", "Asia/Tokyo")!,
                             timeZone: "Asia/Tokyo", currency: "JPY",
                             lines: [LineDraft(name: "焼肉", amountMinor: 24_800, consumers: [ConsumerDraft(trip.me.id)])],
                             payments: [PaymentDraft(trip.me.id, amountMinor: 24_800)])
    draft.planId = dinner.id
    let expense = try trip.store.createExpense(draft)
    #expect(expense.planId == dinner.id)
    let editable = try trip.store.editableExpense(id: expense.id)
    #expect(editable.draft.planId == dinner.id)
    var unlinked = editable.draft
    unlinked.planId = nil
    try trip.store.updateExpense(id: expense.id, unlinked, expectedVersion: editable.version)
    #expect(try trip.store.editableExpense(id: expense.id).draft.planId == nil)
    draft.planId = EntityID()
    #expect(throws: PlanError.notFound(.linkedPlan)) { try trip.store.createExpense(draft) }
}

@Test func expenseLinkedToADeletedPlanStaysEditableAndBecomesUnlinked() throws {
    let trip = try Trip()
    let dinner = try trip.plan(.meal, "焼肉", "2026-12-16", "18:00")
    let bill = try trip.expense("焼肉", "2026-12-16 19:30", plan: dinner)
    try trip.store.deletePlan(id: dinner.id)
    let editable = try trip.store.editableExpense(id: bill.id)
    var fixed = editable.draft
    fixed.merchant = "焼肉 琉球の牛"
    try trip.store.updateExpense(id: bill.id, fixed, expectedVersion: editable.version)
    #expect(try trip.store.editableExpense(id: bill.id).draft.planId == nil)
}

private func shape(_ segments: [Journey.Segment]) -> [[String]] {
    segments.map { segment in
        switch segment {
        case .day(let day): [day.date]
        case .blank(let days): days.map(\.date)
        }
    }
}

private func blankRuns(_ segments: [Journey.Segment]) -> Int {
    segments.count { if case .blank = $0 { true } else { false } }
}

@Test func blankTripDaysCollapseIntoRuns() throws {
    let trip = try Trip(startsOn: "2026-12-15", endsOn: "2026-12-19")
    let all = try trip.journey().segments(expanded: [], keepOpen: nil)
    #expect(shape(all) == [["2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19"]])
    #expect(blankRuns(all) == 1)

    try trip.plan(.sight, "浅草寺", "2026-12-17")
    let split = try trip.journey().segments(expanded: [], keepOpen: nil)
    #expect(shape(split) == [["2026-12-15", "2026-12-16"], ["2026-12-17"], ["2026-12-18", "2026-12-19"]])
    #expect(blankRuns(split) == 2)
}

@Test func aSingleBlankDayStaysOpen() throws {
    let trip = try Trip(startsOn: "2026-12-15", endsOn: "2026-12-17")
    try trip.plan(.sight, "浅草寺", "2026-12-15")
    try trip.plan(.sight, "上野", "2026-12-17")
    #expect(blankRuns(try trip.journey().segments(expanded: [], keepOpen: nil)) == 0)
}

@Test func lodgingNightsAloneStillCountAsBlank() throws {
    let trip = try Trip(startsOn: "2026-12-15", endsOn: "2026-12-19")
    try trip.plan(.lodging, "那霸住宿", "2026-12-15", end: ("2026-12-18", "11:00"))
    let segments = try trip.journey().segments(expanded: [], keepOpen: nil)
    #expect(shape(segments) == [["2026-12-15"], ["2026-12-16", "2026-12-17"], ["2026-12-18"], ["2026-12-19"]])
}

@Test func expandedRunsAndTodaySplitBackIntoDays() throws {
    let trip = try Trip(startsOn: "2026-12-15", endsOn: "2026-12-19")
    let journey = try trip.journey()
    #expect(blankRuns(journey.segments(expanded: ["2026-12-15"], keepOpen: nil)) == 0)
    #expect(journey.segments(expanded: ["2026-12-15"], keepOpen: nil).count == 5)
    let today = journey.segments(expanded: [], keepOpen: "2026-12-17")
    #expect(shape(today) == [["2026-12-15", "2026-12-16"], ["2026-12-17"], ["2026-12-18", "2026-12-19"]])
    #expect(blankRuns(today) == 2)
}

@Test func anExpandedRunStaysOpenAfterAPlanLandsOnItsFirstDay() throws {
    let trip = try Trip(startsOn: "2026-12-15", endsOn: "2026-12-19")
    #expect(blankRuns(try trip.journey().segments(expanded: ["2026-12-17"], keepOpen: nil)) == 0)
    let expanded: Set<String> = ["2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19"]
    try trip.plan(.sight, "浅草寺", "2026-12-15")
    let segments = try trip.journey().segments(expanded: expanded, keepOpen: nil)
    #expect(blankRuns(segments) == 0)
    #expect(segments.count == 5)
    #expect(blankRuns(try trip.journey().segments(expanded: ["2026-12-15"], keepOpen: nil)) == 1)
}
