import Foundation
import LedgerDomain
import Testing

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: GeoPoint(latitude: 30.25, longitude: 120.15), radius: 150,
                                 origin: .pinned, state: .confirmed, createdAt: .distantPast)
private let twoHundredMetres = GeoPoint(latitude: 30.2518, longitude: 120.15)
private let oneHundredEightyMetres = GeoPoint(latitude: 30.25162, longitude: 120.15)
private let park = GeoPoint(latitude: 30.26, longitude: 120.16)

@Test func anAccurateFixWellAwayFromHomeCountsAsLeaving() {
    #expect(FootprintPlan.hasLeftHome(park, accuracy: 10, places: [home], now: now))
    #expect(FootprintPlan.hasLeftHome(twoHundredMetres, accuracy: 20, places: [home], now: now))
}

@Test func aCoarseFixDoesNotCountAsLeaving() {
    #expect(!FootprintPlan.hasLeftHome(park, accuracy: 300, places: [home], now: now))
}

@Test func aFixWhoseErrorReachesBackIntoHomeDoesNotCountAsLeaving() {
    #expect(!FootprintPlan.hasLeftHome(oneHundredEightyMetres, accuracy: 40, places: [home], now: now))
    #expect(FootprintPlan.hasLeftHome(oneHundredEightyMetres, accuracy: 20, places: [home], now: now))
}
