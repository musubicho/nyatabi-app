import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private struct MapTrip {
    let store: LedgerStore
    let ledger: Ledger
    let date = "2026-10-13"

    init() throws {
        store = try LedgerStore.inMemory()
        ledger = try store.createLedger(name: "Map QA", currency: "JPY", startsOn: "2026-10-12", endsOn: "2026-10-15", myName: "QA").ledger
    }

    func plan(_ title: String, time: String? = "09:00", located: Bool = true, kind: PlanKind = .sight,
              endDate: String? = nil, endTime: String? = nil) throws -> Plan {
        try store.savePlan(id: nil, PlanDraft(ledgerId: ledger.id, kind: kind, title: title, startDate: date, startTime: time,
                                             endDate: endDate, endTime: endTime, timeZone: "Asia/Tokyo"),
                           place: located ? Candidate(name: title, latitude: 35, longitude: 139) : nil,
                           endPlace: kind.isTransport ? Candidate(name: "Arrival", latitude: 36, longitude: 140) : nil)
    }

    func day(_ date: String? = nil) throws -> JourneyMapDay {
        try store.writer.read { db in
            JourneyMapDay(date: date ?? self.date, plans: try LedgerStore.fetchPlans(db, ledgerId: ledger.id),
                          places: Dictionary(uniqueKeysWithValues: try LedgerStore.fetchPlaces(db, ledgerId: ledger.id).map { ($0.id, $0) }),
                          timeZone: "Asia/Tokyo")
        }
    }
}

@Test func mapKeepsMissingStopAndDoesNotInventShortcut() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Museum", time: "09:00")
    let missing = try trip.plan("Unknown cafe", time: "12:00", located: false)
    _ = try trip.plan("Beach", time: "15:00")
    let day = try trip.day()
    #expect(day.events.map(\.number) == [1, 2, 3])
    #expect(day.located.map(\.number) == [1, 3])
    #expect(day.legs.isEmpty)
    try trip.store.setPlanCanceled(id: missing.id, true)
    #expect(try trip.day().legs.count == 1)
    try trip.store.setPlanCanceled(id: missing.id, false)
    #expect(try trip.day().legs.isEmpty)
}

@Test func mapDoesNotScheduleUntimedPlansOrDailyHotelReturn() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Maybe lunch", time: nil)
    _ = try trip.plan("Hotel", time: "16:00", kind: .lodging, endDate: "2026-10-15", endTime: "10:00")
    let first = try trip.day()
    #expect(first.events.first { $0.plan.title == "Maybe lunch" }?.number == nil)
    let middle = try trip.day("2026-10-14")
    #expect(middle.events.count == 1)
    #expect(middle.events.first?.role == .stay)
    #expect(middle.legs.isEmpty)
    #expect(try trip.day("2026-10-15").events.first?.role == .checkOut)
}

@Test func mapTransportConnectsToActualArrivalAndSharesNumber() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Station cafe", time: "07:00")
    let train = try trip.plan("Train", time: "09:00", kind: .train, endDate: trip.date, endTime: "11:00")
    _ = try trip.plan("Museum", time: "12:00")
    let day = try trip.day()
    #expect(day.events.filter { $0.plan.id == train.id }.map(\.number) == [2, 2])
    #expect(day.legs.filter { $0.transport == nil }.count == 2)
    #expect(day.legs.first { $0.from.plan.id == train.id && $0.transport == nil }?.from.role == .arrival)
    #expect(day.legs.first { $0.transport == .train }?.plannedDuration == 7200)
}

@Test func mapCrossDayTransportDoesNotStretchLocalMap() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Night train", time: "23:00", kind: .train, endDate: "2026-10-14", endTime: "07:00")
    let departure = try trip.day()
    let arrival = try trip.day("2026-10-14")
    #expect(departure.events.map(\.role) == [.departure])
    #expect(arrival.events.map(\.role) == [.arrival])
    #expect(departure.legs.isEmpty && arrival.legs.isEmpty)
}

@Test func mapOverlappingVisitsDoNotClaimAValidConnection() throws {
    let trip = try MapTrip()
    let museum = try trip.plan("Museum", time: "09:00", endDate: trip.date, endTime: "12:00")
    let lunch = try trip.plan("Lunch", time: "11:00")
    let day = try trip.day()
    #expect(day.legs.isEmpty)
    #expect(day.conflicts.count == 2)
    #expect(day.events.map(\.plan.id) == [museum.id, lunch.id])
}

@Test func mapPlaceAndTimeChangesInvalidateEstimateButTimeKeepsChoice() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Museum")
    let lunch = try trip.plan("Lunch", time: "12:00")
    let leg = try #require(trip.day().legs.first)
    var cache = JourneyRouteCache()
    cache.choices[leg.preferenceKey] = .walk
    cache.estimates[leg.cacheKey] = .init(times: [.walk: 600])
    try trip.store.saveJourneyRouteCache(cache, ledgerId: trip.ledger.id)
    #expect(try trip.store.journeyRouteCache(ledgerId: trip.ledger.id).mode(for: leg) == .walk)
    _ = try trip.store.updatePlan(id: lunch.id, lunch.draft.postponed(minutes: 60))
    let later = try #require(trip.day().legs.first)
    #expect(later.cacheKey != leg.cacheKey)
    #expect(later.preferenceKey == leg.preferenceKey)
    cache.prune(keeping: [later])
    #expect(cache.estimates.isEmpty)
    #expect(cache.mode(for: later) == .walk)
    _ = try trip.store.savePlan(id: lunch.id, lunch.draft, place: Candidate(name: "New cafe", latitude: 34, longitude: 138), endPlace: nil)
    let relocated = try #require(trip.day().legs.first)
    cache.prune(keeping: [relocated])
    #expect(cache.choices.isEmpty)
}

@Test func mapEstimateExpiryAndCacheAreIndependentOfChat() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Museum")
    _ = try trip.plan("Lunch", time: "12:00")
    let leg = try #require(trip.day().legs.first)
    let now = Date()
    var cache = JourneyRouteCache()
    cache.estimates[leg.cacheKey] = .init(times: [.walk: 600], updatedAt: now)
    #expect(cache.estimates[leg.cacheKey]!.isFresh(at: now.addingTimeInterval(86_399)))
    #expect(!cache.estimates[leg.cacheKey]!.isFresh(at: now.addingTimeInterval(86_400)))
    try trip.store.saveJourneyRouteCache(cache, ledgerId: trip.ledger.id)
    try trip.store.writer.write { try $0.execute(sql: "DELETE FROM message") }
    #expect(try trip.store.journeyRouteCache(ledgerId: trip.ledger.id).estimates[leg.cacheKey]?.times[.walk] == 600)
    try trip.store.deleteLedger(id: trip.ledger.id)
    #expect(try trip.store.journeyRouteCache(ledgerId: trip.ledger.id).estimates.isEmpty)
}

@Test func mapOrdersTimeZonesByInstantAndRetainsRepeatedVisits() throws {
    let trip = try MapTrip()
    let first = try trip.plan("First", time: "09:00")
    let second = try trip.plan("Second", time: "08:30")
    var draft = second.draft
    draft.timeZone = "Asia/Shanghai" // 09:30 in Japan, despite the earlier displayed clock.
    draft.placeId = first.placeId
    _ = try trip.store.updatePlan(id: second.id, draft)
    let day = try trip.day()
    #expect(day.events.map(\.plan.id) == [first.id, second.id])
    #expect(day.located.count == 2)
    #expect(day.events.first?.place?.id == day.events.last?.place?.id)
    #expect(day.legs.count == 1)
}

@Test func mapDetectsPlansInsideTransportAndJourneyIncludesArrivalDay() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Train", time: "09:00", kind: .train, endDate: trip.date, endTime: "11:00")
    let impossible = try trip.plan("Museum during train", time: "10:00")
    let day = try trip.day()
    #expect(day.conflicts.contains { $0.hasPrefix(impossible.id.description) })
    #expect(day.legs.allSatisfy { $0.transport != nil })
    let overnight = try trip.plan("Night train", time: "23:00", kind: .train, endDate: "2026-10-16", endTime: "07:00")
    let journey = try trip.store.writer.read { db in
        Journey(ledger: trip.ledger, rows: [], plans: try LedgerStore.fetchPlans(db, ledgerId: trip.ledger.id))
    }
    #expect(journey?.days.first { $0.date == "2026-10-16" }?.items.contains(.arrival(overnight.id)) == true)
}

@Test func mapLateEstimatePreservesUserChoiceFromAnotherView() throws {
    let trip = try MapTrip()
    _ = try trip.plan("Museum")
    _ = try trip.plan("Lunch", time: "12:00")
    let leg = try #require(trip.day().legs.first)
    try trip.store.updateJourneyRouteCache(ledgerId: trip.ledger.id) { $0.choices[leg.preferenceKey] = .walk }
    try trip.store.updateJourneyRouteCache(ledgerId: trip.ledger.id) { $0.estimates[leg.cacheKey] = .init(times: [.walk: 900, .car: 300]) }
    let cache = try trip.store.journeyRouteCache(ledgerId: trip.ledger.id)
    #expect(cache.mode(for: leg) == .walk)
    #expect(cache.estimates[leg.cacheKey]?.times[.car] == 300)
}
