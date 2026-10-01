import Foundation
import LedgerDomain
import Testing

private let now = ISO8601DateFormatter().date(from: "2026-10-01T03:00:00Z")!

private func trip(_ start: String = "2026-11-02", _ end: String = "2026-11-06") -> Ledger {
    Ledger(id: EntityID(), name: "冲绳", type: "trip", defaultCurrency: "JPY", settlementCurrency: "CNY", createdAt: .distantPast, updatedAt: .distantPast,
           startsOn: start, endsOn: end, timeZone: "Asia/Tokyo", version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private func plan(_ kind: PlanKind, _ title: String, date: String? = nil, end: String? = nil, placeId: EntityID? = nil,
                  confirmation: String? = nil, canceled: Bool = false) -> Plan {
    Plan(id: EntityID(), draft: PlanDraft(ledgerId: EntityID(), kind: kind, title: title, placeId: placeId, startDate: date, endDate: end, confirmation: confirmation),
         canceledAt: canceled ? .distantPast : nil, createdAt: .distantPast, updatedAt: .distantPast, version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private func person(_ name: String) -> Participant {
    Participant(id: EntityID(), ledgerId: EntityID(), name: name, createdAt: .distantPast, updatedAt: .distantPast, version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private let idea = plan(.sight, "美ら海水族馆")

private func checklist(_ ledger: Ledger = trip(), plans: [Plan], unclaimed: [Participant] = [], othersJoined: Bool = false,
                       dismissed: Set<TripChecklistItem> = []) -> TripChecklist {
    TripChecklist(ledger: ledger, plans: plans, unclaimed: unclaimed, othersJoined: othersJoined, dismissed: dismissed, now: now)
}

@Test func unbookedLodgingIsListedByDateAndLeavesOnceBookedOrCanceled() {
    let motobu = plan(.lodging, "本部住宿", date: "2026-11-05", end: "2026-11-06")
    let naha = plan(.lodging, "那霸住宿", date: "2026-11-02", end: "2026-11-05")
    let list = checklist(plans: [motobu, naha, idea])
    #expect(list.items == [.lodging])
    #expect(list.unbookedLodging.map(\.title) == ["那霸住宿", "本部住宿"])

    var booked = naha
    booked.confirmation = "A123"
    var placed = motobu
    placed.placeId = EntityID()
    #expect(checklist(plans: [booked, motobu, idea]).unbookedLodging.map(\.title) == ["本部住宿"])
    #expect(checklist(plans: [booked, placed, idea]).items.isEmpty)
    #expect(checklist(plans: [booked, plan(.lodging, "本部住宿", date: "2026-11-05", end: "2026-11-06", canceled: true), idea]).items.isEmpty)
}

@Test func aTripWithNightsButNoLodgingAsksForOneAndADayTripDoesNot() {
    let list = checklist(plans: [idea])
    #expect(list.items == [.lodging])
    #expect(list.unbookedLodging.isEmpty)
    #expect(checklist(trip("2026-11-02", "2026-11-02"), plans: [idea]).items.isEmpty)
}

@Test func ideasShowUntilThereIsALiveOne() {
    #expect(checklist(trip("2026-11-02", "2026-11-02"), plans: []).items == [.ideas])
    #expect(checklist(trip("2026-11-02", "2026-11-02"), plans: [idea]).items.isEmpty)
    #expect(checklist(trip("2026-11-02", "2026-11-02"), plans: [plan(.sight, "古宇利岛", canceled: true)]).items == [.ideas])
}

@Test func inviteShowsUnclaimedPeopleUntilSomeoneElseJoins() {
    let dayTrip = trip("2026-11-02", "2026-11-02")
    let list = checklist(dayTrip, plans: [idea], unclaimed: [person("阿树"), person("小林")])
    #expect(list.items == [.invite])
    #expect(list.unclaimedNames == ["阿树", "小林"])
    #expect(checklist(dayTrip, plans: [idea], unclaimed: [person("阿树")], othersJoined: true).items.isEmpty)
    #expect(checklist(dayTrip, plans: [idea], unclaimed: []).items.isEmpty)
}

@Test func dismissedItemsAndStartedTripsShowNothing() {
    #expect(checklist(plans: [], unclaimed: [person("阿树")], dismissed: [.lodging, .invite]).items == [.ideas])
    #expect(checklist(trip("2026-09-30", "2026-10-04"), plans: [], unclaimed: [person("阿树")]).items.isEmpty)
}
