import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private func candidate(_ stay: Bool = false) -> FootprintVisit {
    FootprintVisit(id: "sample", startedAt: Date(timeIntervalSince1970: 100), endedAt: Date(timeIntervalSince1970: 200),
                   center: GeoPoint(latitude: 35, longitude: 135), hasStay: stay)
}

@Test func uncertainLocationsAreNotCountedUntilConfirmedAndChoicesSurviveReindexing() throws {
    let store = try FootprintStore.inMemory(), token = try store.recognitionState().token
    let visit = candidate()
    try store.saveDetectedVisits([visit], pointCount: 1, token: token)
    try store.resolveVisits(key: visit.geocodeKey, name: .init(countryCode: "JP", city: "Kyoto", timeZoneIdentifier: "Asia/Tokyo"), token: token)
    #expect(try store.cities().isEmpty)
    try store.decideVisits(countryCode: "JP", city: "Kyoto", decision: .transit)
    try store.saveDetectedVisits([candidate(true)], pointCount: 2, token: token)
    try store.resolveVisits(key: visit.geocodeKey, name: .init(countryCode: "JP", city: "Kyoto", timeZoneIdentifier: "Asia/Tokyo"), token: token)
    #expect(try store.visits().first?.decision == .transit)
    #expect(try store.cities().isEmpty)
}

@Test func clearingHistoryRejectsAnInFlightRecognitionResult() throws {
    let store = try FootprintStore.inMemory(), token = try store.recognitionState().token
    try store.clearAll()
    #expect(try !store.saveDetectedVisits([candidate()], pointCount: 1, token: token))
    #expect(try !store.resolveVisits(key: candidate().geocodeKey, name: .init(countryCode: "JP", city: "Kyoto", timeZoneIdentifier: nil), token: token))
    #expect(try store.visits().isEmpty)
    #expect(try store.cachedCityName(key: candidate().geocodeKey) == nil)
}

@Test func importingTheSameFixTwiceDoesNotDuplicateOrLoseSegments() throws {
    let store = try FootprintStore.inMemory()
    let point = TrackPoint(at: Date(timeIntervalSince1970: 100), latitude: 35, longitude: 135, accuracy: 50, source: .imported, segmentID: "segment")
    try store.append(batches: [[point]], progress: { _ in })
    try store.append(batches: [[point]], progress: { _ in })
    let points = try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)])
    #expect(points == [point])
}

@Test func aNewCityCheckInRetainsItsLocalCalendarDate() throws {
    let store = try FootprintStore.inMemory()
    let at = try #require(ISO8601DateFormatter().date(from: "2025-12-31T16:30:00Z"))
    try store.recordCity(countryCode: "JP", city: "Kyoto", at: at, point: GeoPoint(latitude: 35, longitude: 135), timeZoneIdentifier: "Asia/Tokyo")
    #expect(try store.visits().first?.dates == ["2026-01-01"])
}
