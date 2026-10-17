import Foundation
import LedgerDomain
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

private func plan(_ title: String, date: String?, time: String? = nil, zone: String? = nil, canceled: Bool = false) -> Plan {
    var draft = PlanDraft(ledgerId: EntityID(), kind: .sight, title: title, startDate: date, startTime: time)
    draft.timeZone = zone
    return Plan(id: EntityID(), draft: draft, canceledAt: canceled ? .distantPast : nil, createdAt: .distantPast, updatedAt: .distantPast,
                version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

@Test func todayListsTimedPlansInOrderThenUntimedOnes() {
    let plans = [
        plan("水族馆", date: "2027-01-10", time: "13:00"),
        plan("自由活动", date: "2027-01-10"),
        plan("早饭", date: "2027-01-10", time: "08:30"),
        plan("取消的", date: "2027-01-10", time: "11:00", canceled: true),
        plan("明天", date: "2027-01-11", time: "09:00"),
        plan("想去", date: nil),
    ]
    let agenda = TripAgenda(plans: plans, now: at("2027-01-10T02:00:00Z"), timeZone: tokyo)
    #expect(agenda.today.map(\.plan.title) == ["早饭", "水族馆", "自由活动"])
    #expect(agenda.today.first?.localTime == "08:30")
}

@Test func nextIsTheFirstPlanStillAheadEvenOnALaterDay() {
    let plans = [
        plan("早饭", date: "2027-01-10", time: "08:30"),
        plan("后天", date: "2027-01-12", time: "09:00"),
        plan("明天", date: "2027-01-11", time: "10:00"),
    ]
    #expect(TripAgenda(plans: plans, now: at("2027-01-09T23:00:00Z"), timeZone: tokyo).next?.plan.title == "早饭")
    #expect(TripAgenda(plans: plans, now: at("2027-01-10T05:00:00Z"), timeZone: tokyo).next?.plan.title == "明天")
}

@Test func nextReadsEachPlansOwnTimeZone() {
    let plans = [
        plan("东京出发", date: "2027-01-10", time: "18:00"),
        plan("首尔落地后", date: "2027-01-10", time: "17:30", zone: "Asia/Bangkok"),
    ]
    let agenda = TripAgenda(plans: plans, now: at("2027-01-10T08:00:00Z"), timeZone: tokyo)
    #expect(agenda.next?.plan.title == "东京出发")
}

@Test func anUntimedPlanOnALaterDayCountsAsNext() {
    let plans = [plan("明天自由活动", date: "2027-01-11")]
    let agenda = TripAgenda(plans: plans, now: at("2027-01-10T05:00:00Z"), timeZone: tokyo)
    #expect(agenda.next?.plan.title == "明天自由活动")
    #expect(agenda.next?.localTime == nil)
}
