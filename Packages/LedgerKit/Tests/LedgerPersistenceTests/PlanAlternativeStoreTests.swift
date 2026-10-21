import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func tripWithIsland() throws -> (LedgerStore, Ledger, Plan) {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", startsOn: "2026-10-22", endsOn: "2026-10-25", myName: "innei")
    let island = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "古宇利岛", startDate: "2026-10-23", startTime: "14:00", endDate: "2026-10-23", endTime: "17:00"))
    return (store, ledger, island)
}

private func aquarium(_ plan: Plan) -> PlanDraft {
    var draft = plan.draft
    draft.title = "美丽海水族馆"
    draft.note = "下雨时"
    return draft
}

private func alternatives(_ store: LedgerStore, _ ledgerId: EntityID) throws -> [PlanAlternative] {
    try store.writer.read { try LedgerStore.fetchPlanAlternatives($0, ledgerId: ledgerId) }
}

@Test func anAlternativeIsStoredUnderItsPlanAndSynced() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    #expect(alternative.planId == island.id)
    #expect(alternative.title == "美丽海水族馆")
    #expect(alternative.startTime == "14:00")
    #expect(alternative.note == "下雨时")
    #expect(try alternatives(store, ledger.id).map(\.id) == [alternative.id])
    #expect(try actions(store).contains { $0.entity == .planAlternative && $0.entityId == alternative.id })
}

@Test func anAlternativeCanTakeANewPlace() throws {
    let (store, _, island) = try tripWithIsland()
    let place = Candidate(name: "美ら海水族館", latitude: 26.69, longitude: 127.88, providerId: "churaumi")
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: place, endPlace: nil)
    let stored = try #require(try store.writer.read { try Place.fetchOne($0, key: alternative.placeId?.description) })
    #expect(stored.name == "美ら海水族館")
}

@Test func aPlanTakesAtMostThreeAlternatives() throws {
    let (store, _, island) = try tripWithIsland()
    for _ in 0..<3 { try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil) }
    #expect(throws: PlanError.tooManyAlternatives) { try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil) }
}

@Test func alternativesKeepTheOrderTheyWereAdded() throws {
    let (store, ledger, island) = try tripWithIsland()
    var second = aquarium(island)
    second.title = "国际通"
    let first = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    let next = try store.addPlanAlternative(planId: island.id, second, place: nil, endPlace: nil)
    #expect(try alternatives(store, ledger.id).map(\.id) == [first.id, next.id])
}

@Test func editingAnAlternativeBumpsItsVersion() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    var edited = alternative.draft
    edited.startTime = "13:00"
    let saved = try store.updatePlanAlternative(id: alternative.id, edited, place: nil, endPlace: nil)
    #expect(saved.startTime == "13:00")
    #expect(saved.version == alternative.version + 1)
    #expect(try alternatives(store, ledger.id).first?.startTime == "13:00")
}

@Test func deletingAnAlternativeHidesIt() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.deletePlanAlternative(id: alternative.id)
    #expect(try alternatives(store, ledger.id).isEmpty)
    for _ in 0..<3 { try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil) }
}

@Test func deletingThePlanDeletesItsAlternatives() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.deletePlan(id: island.id)
    #expect(try alternatives(store, ledger.id).isEmpty)
    #expect(try actions(store).filter { $0.entity == .planAlternative && $0.entityId == alternative.id }.count == 2)
}

@Test func cancelingThePlanKeepsItsAlternatives() throws {
    let (store, ledger, island) = try tripWithIsland()
    try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.setPlanCanceled(id: island.id, true)
    #expect(try alternatives(store, ledger.id).count == 1)
}

@Test func anAlternativeNeedsALivePlan() throws {
    let (store, _, island) = try tripWithIsland()
    try store.deletePlan(id: island.id)
    #expect(throws: PlanError.notFound(.alternativePlan)) { try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil) }
}

@Test func companionsReceiveAlternatives() throws {
    let (mine, ledger, island) = try tripWithIsland()
    let alternative = try mine.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    let theirs = try LedgerStore.inMemory()
    #expect(try theirs.applyRemote(delivered(try actions(mine))).isEmpty)
    #expect(try alternatives(theirs, ledger.id).map(\.id) == [alternative.id])
}

private func plan(_ store: LedgerStore, _ id: EntityID) throws -> Plan {
    try #require(try store.writer.read { try Plan.fetchOne($0, key: id.description) })
}

@Test func swappingPutsTheAlternativeInThePlansPlace() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.swapPlanAlternative(id: alternative.id, reason: .rain)
    let main = try plan(store, island.id)
    #expect(main.title == "美丽海水族馆")
    #expect(main.note == "下雨时")
    #expect(main.version == island.version + 1)
    let demoted = try #require(try alternatives(store, ledger.id).first)
    #expect(demoted.id == alternative.id)
    #expect(demoted.planId == island.id)
    #expect(demoted.title == "古宇利岛")
    #expect(demoted.note == nil)
    #expect(demoted.swapReason == .rain)
    #expect(demoted.swappedAt != nil)
    #expect(demoted.version == alternative.version + 1)
    let touched = try actions(store).suffix(2).map(\.entity)
    #expect(Set(touched) == [.plan, .planAlternative])
}

@Test func swappingBackRestoresThePlanAndClearsTheReason() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.swapPlanAlternative(id: alternative.id, reason: .rain)
    try store.swapPlanAlternative(id: alternative.id, reason: nil)
    #expect(try plan(store, island.id).title == "古宇利岛")
    let back = try #require(try alternatives(store, ledger.id).first)
    #expect(back.title == "美丽海水族馆")
    #expect(back.swapReason == nil)
}

@Test func swappingBackClearsTheSwapMark() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.swapPlanAlternative(id: alternative.id, reason: .rain)
    try store.swapPlanAlternative(id: alternative.id, reason: .rain)
    let back = try #require(try alternatives(store, ledger.id).first)
    #expect(back.title == "美丽海水族馆")
    #expect(back.swappedAt == nil && back.swapReason == nil)
}

@Test func aSwapReasonFromANewerAppStillReadsAndSurvivesAnEdit() throws {
    let (store, ledger, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.writer.write { try $0.execute(sql: "UPDATE planAlternative SET swapReason = 'wind', swappedAt = ? WHERE id = ?", arguments: [Date(), alternative.id.description]) }
    let read = try #require(try alternatives(store, ledger.id).first)
    #expect(read.swapReason?.rawValue == "wind")
    var draft = read.draft
    draft.note = "刮风时"
    try store.updatePlanAlternative(id: read.id, draft, place: nil, endPlace: nil)
    #expect(try store.writer.read { try String.fetchOne($0, sql: "SELECT swapReason FROM planAlternative WHERE id = ?", arguments: [read.id.description]) } == "wind")
}

@Test func movingThePlanToAnotherDayMovesItsBackups() throws {
    let (store, ledger, island) = try tripWithIsland()
    var overnight = aquarium(island)
    overnight.endDate = "2026-10-24"
    let alternative = try store.addPlanAlternative(planId: island.id, overnight, place: nil, endPlace: nil)
    var moved = island.draft
    moved.startDate = "2026-10-24"
    moved.endDate = "2026-10-24"
    try store.updatePlan(id: island.id, moved)
    let shifted = try #require(try alternatives(store, ledger.id).first)
    #expect(shifted.id == alternative.id && shifted.startDate == "2026-10-24" && shifted.endDate == "2026-10-25" && shifted.startTime == "14:00")
    var retitled = moved
    retitled.title = "古宇利岛大桥"
    try store.updatePlan(id: island.id, retitled)
    #expect(try alternatives(store, ledger.id).first?.version == shifted.version)
}

@Test func swappingKeepsTheCanceledState() throws {
    let (store, _, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.setPlanCanceled(id: island.id, true)
    try store.swapPlanAlternative(id: alternative.id, reason: nil)
    #expect(try plan(store, island.id).canceledAt != nil)
}

@Test func aDeletedAlternativeCannotBeSwappedIn() throws {
    let (store, _, island) = try tripWithIsland()
    let alternative = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.deletePlanAlternative(id: alternative.id)
    #expect(throws: PlanError.notFound(.alternative)) { try store.swapPlanAlternative(id: alternative.id, reason: .rain) }
}

@Test func companionsSeeTheSwap() throws {
    let (mine, ledger, island) = try tripWithIsland()
    let alternative = try mine.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    let theirs = try LedgerStore.inMemory()
    #expect(try theirs.applyRemote(delivered(try actions(mine))).isEmpty)
    let seen = try actions(mine).count
    try mine.swapPlanAlternative(id: alternative.id, reason: .rain)
    #expect(try theirs.applyRemote(delivered(Array(try actions(mine).dropFirst(seen)))).isEmpty)
    #expect(try plan(theirs, island.id).title == "美丽海水族馆")
    #expect(try alternatives(theirs, ledger.id).first?.title == "古宇利岛")
}

@Test func theAgentSeesLiveAlternatives() throws {
    let (store, ledger, island) = try tripWithIsland()
    let kept = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    let dropped = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.deletePlanAlternative(id: dropped.id)
    let facts = try #require(try store.harnessLedgerFacts(ledgerId: ledger.id.description))
    let rows = try #require(facts["alternatives"] as? [[String: Any]])
    #expect(rows.compactMap { $0["id"] as? String } == [kept.id.description])
    #expect(rows.first?["planId"] as? String == island.id.description)
}

@Test func undoingAPlanDeleteBringsBackItsAlternatives() throws {
    let (store, ledger, island) = try tripWithIsland()
    let kept = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    let earlier = try store.addPlanAlternative(planId: island.id, aquarium(island), place: nil, endPlace: nil)
    try store.deletePlanAlternative(id: earlier.id)
    try store.deletePlan(id: island.id)
    try store.restorePlan(id: island.id)
    #expect(try alternatives(store, ledger.id).map(\.id) == [kept.id])
}
