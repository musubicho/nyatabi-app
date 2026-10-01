import Foundation
import LedgerDomain
import Testing

private let ledgerId = EntityID()

private func plan(_ title: String, _ startDate: String?, _ startTime: String? = nil, canceled: Bool = false, deleted: Bool = false,
                  created: TimeInterval = 0) -> Plan {
    Plan(id: EntityID(), draft: PlanDraft(ledgerId: ledgerId, kind: .sight, title: title, startDate: startDate, startTime: startTime),
         canceledAt: canceled ? Date() : nil, createdAt: Date(timeIntervalSince1970: created), updatedAt: Date(), deletedAt: deleted ? Date() : nil,
         version: 1, createdBy: ledgerId, updatedBy: ledgerId)
}

private func proposal(_ title: String?, date: String? = nil) throws -> ExpenseProposal {
    var json = #"{"merchant":"x","amount":"100","currency":"JPY","payer":"a""#
    if let title { json += #","plan":"\#(title)""# }
    if let date { json += #","plan_date":"\#(date)""# }
    return try ExpenseProposal.decode(json + "}")
}

private let trip = [
    plan("美ら海水族館", "2027-01-10", "13:00"),
    plan("午饭", "2027-01-09", "12:00"),
    plan("午饭", "2027-01-11", "12:00"),
    plan("古宇利岛", nil),
    plan("首里城", "2027-01-09", canceled: true),
    plan("万座毛", "2027-01-10", deleted: true),
]

@Test func expenseMatchesOneDatedLivePlanByTitle() throws {
    #expect(try proposal(" 美ら海水族館 ").matchPlan(in: trip)?.id == trip[0].id)
    #expect(try proposal("午饭", date: "2027-01-11").matchPlan(in: trip)?.id == trip[2].id)
    #expect(try proposal("午饭").matchPlan(in: trip) == nil)
    #expect(try proposal("古宇利岛").matchPlan(in: trip) == nil)
    #expect(try proposal("首里城").matchPlan(in: trip) == nil)
    #expect(try proposal("万座毛").matchPlan(in: trip) == nil)
    #expect(try proposal("国际通").matchPlan(in: trip) == nil)
    #expect(try proposal(nil).matchPlan(in: trip) == nil)
}

@Test func planChoicesAreTheTripDaysPlansByTimeKeepingTheSelectedOne() {
    let early = plan("早饭", "2027-01-10", "08:00", created: 2)
    let untimed = plan("散步", "2027-01-10", created: 1)
    let canceled = plan("首里城", "2027-01-10", "07:00", canceled: true)
    let prepaid = plan("机票", "2027-01-08", "09:00")
    let plans = [trip[0], early, untimed, canceled, prepaid, trip[1]]
    let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    let lateInShanghai = Date(timeIntervalSince1970: 1_799_508_600)
    #expect(LocalClock.string(lateInShanghai, in: TimeZone(identifier: "Asia/Shanghai")!) == "2027-01-09")
    #expect(Plan.choices(on: lateInShanghai, in: tokyo, plans: plans, keeping: nil).map(\.title) == ["散步", "早饭", "美ら海水族館", "首里城"])
    #expect(Plan.choices(on: lateInShanghai, in: tokyo, plans: plans, keeping: prepaid.id).map(\.title) == ["散步", "早饭", "机票", "美ら海水族館", "首里城"])
}
