import Foundation
import LedgerDomain
import Testing

private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: GeoPoint(latitude: 30.25, longitude: 120.15), radius: 150,
                                 origin: .pinned, state: .confirmed, createdAt: .distantPast)
private let door = GeoPoint(latitude: 30.2501, longitude: 120.1501)
private let park = GeoPoint(latitude: 30.26, longitude: 120.16)
private let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start, endsAt: nil)

@Test func comingBackHomeEndsAnEverydayOuting() {
    #expect(FootprintPlan.outingShouldStop(outing, at: door, leftHome: true, places: [home], inTrip: false, now: start + 1_800))
    #expect(!FootprintPlan.outingShouldStop(outing, at: park, leftHome: true, places: [home], inTrip: false, now: start + 1_800))
}

@Test func startingAtHomeDoesNotEndTheOuting() {
    #expect(!FootprintPlan.outingShouldStop(outing, at: door, leftHome: false, places: [home], inTrip: false, now: start + 60))
}

@Test func aFormerHomeDoesNotEndTheOuting() {
    var old = home
    old.periods = [DateInterval(start: .distantPast, end: start - 86_400)]
    #expect(!FootprintPlan.outingShouldStop(outing, at: door, leftHome: true, places: [old], inTrip: false, now: start + 1_800))
    var suggested = home
    suggested.state = .suggested
    #expect(!FootprintPlan.outingShouldStop(outing, at: door, leftHome: true, places: [suggested], inTrip: false, now: start + 1_800))
}

@Test func fourHoursEndAnyOuting() {
    #expect(FootprintPlan.outingShouldStop(outing, at: nil, leftHome: false, places: [], inTrip: false, now: start + FootprintPlan.outingCap))
    #expect(FootprintPlan.outingShouldStop(outing, at: park, leftHome: true, places: [home], inTrip: true, now: start + FootprintPlan.outingCap))
    #expect(!FootprintPlan.outingShouldStop(outing, at: nil, leftHome: false, places: [], inTrip: false, now: start + FootprintPlan.outingCap - 1))
}

@Test func onATripOnlyTheCapEndsTheOuting() {
    #expect(!FootprintPlan.outingShouldStop(outing, at: door, leftHome: true, places: [home], inTrip: true, now: start + 1_800))
}

@Test func homeIsWhereAConfirmedCurrentHomeContainsThePoint() {
    #expect(FootprintPlan.isAtHome(door, places: [home], now: start))
    #expect(!FootprintPlan.isAtHome(park, places: [home], now: start))
}
