import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func tripStore(actorId: EntityID = EntityID()) throws -> (LedgerStore, Ledger) {
    let store = try LedgerStore.inMemory(actorId: actorId)
    let (ledger, _) = try store.createLedger(name: "关西", currency: "JPY", startsOn: "2026-10-03", endsOn: "2026-10-08", myName: "innei")
    return (store, ledger)
}

private func kyoto(_ ledgerId: EntityID, at date: Date = Date()) -> VisitDraft {
    VisitDraft(ledgerId: ledgerId, countryCode: "JP", region: "京都府", city: "京都市", latitude: 35.0, longitude: 135.77, arrivedAt: date, timeZone: "Asia/Tokyo")
}

@Test func firstArrivalInACityIsStoredAndSynced() throws {
    let (store, ledger) = try tripStore()
    let visit = try #require(try store.recordVisit(kyoto(ledger.id)))
    #expect(visit.createdBy == store.actorId)
    #expect(try store.writer.read { try LedgerStore.fetchVisits($0, ledgerId: ledger.id) }.map(\.id) == [visit.id])
    #expect(try actions(store).contains { $0.entity == .visit && $0.entityId == visit.id })
}

@Test func arrivingAgainInTheSameCityAddsNothing() throws {
    let (store, ledger) = try tripStore()
    try store.recordVisit(kyoto(ledger.id))
    #expect(try store.recordVisit(kyoto(ledger.id, at: Date().addingTimeInterval(3600))) == nil)
    var nara = kyoto(ledger.id)
    nara.region = "奈良県"
    nara.city = "奈良市"
    #expect(try store.recordVisit(nara) != nil)
    #expect(try store.writer.read { try LedgerStore.fetchVisits($0, ledgerId: ledger.id) }.count == 2)
}

@Test func companionsArrivingInTheSameCityKeepBothVisits() throws {
    let (mine, ledger) = try tripStore()
    try mine.recordVisit(kyoto(ledger.id, at: Date(timeIntervalSince1970: 2_000)))
    let theirs = try LedgerStore.inMemory()
    #expect(try theirs.applyRemote(delivered(try actions(mine))).isEmpty)
    try #require(try theirs.recordVisit(kyoto(ledger.id, at: Date(timeIntervalSince1970: 1_000))))
    let fromThem = try actions(theirs).filter { $0.actorId == theirs.actorId }
    #expect(try mine.applyRemote(delivered(fromThem)).isEmpty)
    let visits = try mine.writer.read { try LedgerStore.fetchVisits($0, ledgerId: ledger.id) }
    #expect(Set(visits.map(\.createdBy)) == [mine.actorId, theirs.actorId])
}

@Test func archivedTripTakesNoVisits() throws {
    let (store, ledger) = try tripStore()
    try store.archiveLedger(id: ledger.id)
    #expect(throws: (any Error).self) { try store.recordVisit(kyoto(ledger.id)) }
}

@Test func visitsKeepOnlyCityLevelCoordinates() throws {
    let (store, ledger) = try tripStore()
    var draft = kyoto(ledger.id)
    draft.latitude = 35.011634
    draft.longitude = 135.768117
    let visit = try #require(try store.recordVisit(draft))
    #expect(visit.latitude == 35.01)
    #expect(visit.longitude == 135.77)
}

@Test func myVisitsLeaveOutCompanionArrivals() throws {
    let (mine, ledger) = try tripStore()
    let own = try #require(try mine.recordVisit(kyoto(ledger.id, at: Date(timeIntervalSince1970: 2_000))))
    let theirs = try LedgerStore.inMemory()
    #expect(try theirs.applyRemote(delivered(try actions(mine))).isEmpty)
    var nara = kyoto(ledger.id)
    nara.city = "奈良市"
    try #require(try theirs.recordVisit(nara))
    #expect(try mine.applyRemote(delivered(try actions(theirs).filter { $0.actorId == theirs.actorId })).isEmpty)
    #expect(try mine.myVisits().map(\.id) == [own.id])
}
