import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func tripStore() throws -> (LedgerStore, Ledger) {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "东京", currency: "JPY", startsOn: "2026-12-15", endsOn: "2026-12-22", myName: "innei")
    return (store, ledger)
}

@Test func tripLedgerStartsWithTheDeviceTimeZone() throws {
    let (store, ledger) = try tripStore()
    #expect(ledger.timeZone == TimeZone.current.identifier)
    try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo")
    #expect(try store.writer.read { try Ledger.fetchOne($0, key: ledger.id.description) }?.timeZone == "Asia/Tokyo")
    #expect(throws: PlanError.invalidTimeZone) { try store.setLedgerTimeZone(id: ledger.id, timeZone: "Mars/Base") }
}

@Test func datelessLedgerHasNoTimeZone() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "合租", currency: "CNY", myName: "innei")
    #expect(ledger.timeZone == nil)
}

@Test func createdPlanIsValidatedStoredAndSynced() throws {
    let (store, ledger) = try tripStore()
    let plan = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: " 浅草寺 ", startDate: "2026-12-16", startTime: "09:00", note: " "))
    #expect(plan.title == "浅草寺")
    #expect(plan.note == nil)
    #expect(plan.version == 1)
    let stored = try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }
    #expect(stored.map(\.id) == [plan.id])
    #expect(stored.first?.startTime == "09:00")
    #expect(try actions(store).contains { $0.entity == .plan && $0.entityId == plan.id })
    #expect(throws: PlanError.emptyTitle) { try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .meal, title: "")) }
}

@Test func planValidationUsesTheLedgerTimeZone() throws {
    let (store, ledger) = try tripStore()
    let bus = PlanDraft(ledgerId: ledger.id, kind: .bus, title: "机场巴士", startDate: "2026-12-15", startTime: "10:00",
                        endDate: "2026-12-15", endTime: "09:30", endTimeZone: "Asia/Shanghai")
    try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Shanghai")
    #expect(throws: PlanError.endBeforeStart) { try store.createPlan(bus) }
    try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo")
    #expect(try store.createPlan(bus).endTime == "09:30")
}

@Test func updatingCancelingAndDeletingBumpVersions() throws {
    let (store, ledger) = try tripStore()
    let plan = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .meal, title: "焼肉", startDate: "2026-12-16", startTime: "18:00"))
    let later = try store.updatePlan(id: plan.id, plan.draft.postponed(minutes: 30))
    #expect(later.startTime == "18:30")
    #expect(later.version == 2)
    try store.setPlanCanceled(id: plan.id, true)
    let canceled = try #require(try store.writer.read { try Plan.fetchOne($0, key: plan.id.description) })
    #expect(canceled.canceledAt != nil)
    #expect(canceled.version == 3)
    try store.setPlanCanceled(id: plan.id, false)
    try store.deletePlan(id: plan.id)
    #expect(try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }.isEmpty)
    try store.restorePlan(id: plan.id)
    let restored = try #require(try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }.first)
    #expect(restored.canceledAt == nil)
    #expect(restored.version == 6)
    #expect(throws: PlanError.notFound(.update)) { try store.updatePlan(id: EntityID(), plan.draft) }
}

@Test func savingAPlanWithPlacesUpsertsThemInTheSameWrite() throws {
    let (store, ledger) = try tripStore()
    let pudong = Candidate(name: "浦东机场 T2", latitude: 31.15, longitude: 121.8, providerId: "pvg")
    let haneda = Candidate(name: "羽田机场 T3", latitude: 35.55, longitude: 139.78, providerId: "hnd")
    let draft = PlanDraft(ledgerId: ledger.id, kind: .flight, title: "NH919", startDate: "2026-12-15", startTime: "09:20")
    let flight = try store.savePlan(id: nil, draft, place: pudong, endPlace: haneda)
    let places = try store.writer.read { try Place.fetchAll($0) }
    #expect(Set(places.map(\.id)) == Set([flight.placeId, flight.endPlaceId].compactMap { $0 }))
    var renamed = flight.draft
    renamed.title = "NH919 延误"
    let edited = try store.savePlan(id: flight.id, renamed, place: pudong, endPlace: nil)
    #expect(edited.placeId == flight.placeId)
    #expect(edited.endPlaceId == flight.endPlaceId)
    #expect(try store.writer.read { try Place.fetchCount($0) } == 2)
}

@Test func agentFactsIncludeLivePlans() throws {
    let (store, ledger) = try tripStore()
    let kept = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "浅草寺", startDate: "2026-12-16"))
    let removed = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .meal, title: "一兰"))
    try store.deletePlan(id: removed.id)
    let facts = try #require(try store.harnessLedgerFacts(ledgerId: ledger.id.description))
    let plans = try #require(facts["plans"] as? [[String: Any]])
    #expect(plans.map { $0["id"] as? String } == [kept.id.description])
    #expect(plans.first?["title"] as? String == "浅草寺")
}
