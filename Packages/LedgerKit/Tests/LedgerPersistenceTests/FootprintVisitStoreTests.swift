import Foundation
import GRDB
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

private let nagoya = FootprintStore.CityName(countryCode: "JP", city: "Nagoya", timeZoneIdentifier: "Asia/Tokyo")

@Test func aCityWithoutAStayResolvesAsPassingThrough() throws {
    let store = try FootprintStore.inMemory(), token = try store.recognitionState().token
    try store.saveDetectedVisits([candidate()], pointCount: 1, token: token)
    try store.resolveVisits(key: candidate().geocodeKey, name: nagoya, token: token)
    #expect(try store.visits().map(\.decision) == [.transit])
}

@Test func aCitySwitchesBetweenVisitedAndPassingThrough() throws {
    let store = try FootprintStore.inMemory(), token = try store.recognitionState().token
    try store.saveDetectedVisits([candidate(true)], pointCount: 1, token: token)
    try store.resolveVisits(key: candidate().geocodeKey, name: nagoya, token: token)
    try store.decideVisits(countryCode: "JP", city: "Nagoya", decision: .transit)
    #expect(try store.cities().isEmpty)
    try store.decideVisits(countryCode: "JP", city: "Nagoya", decision: .visited)
    #expect(try store.cities().map(\.city) == ["Nagoya"])
}

@Test func placesAnOlderVersionLeftForReviewOpenAsPassingThrough() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    _ = try FootprintStore.onDisk(at: url)
    try DatabaseQueue(path: url.path).write { db in
        try db.execute(sql: """
            INSERT INTO footprintVisit (id, startedAt, endedAt, latitude, longitude, hasStay, countryCode, city, decision, manual)
            VALUES ('old', 100, 200, 35, 136, 0, 'JP', 'Nagoya', 'review', 0)
            """)
        try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = 'footprint-review-is-transit'")
    }
    #expect(try FootprintStore.onDisk(at: url).visits().map(\.decision) == [.transit])
}

@Test func aCityMarkedAsPassingThroughStaysThatWayWhenAStayIsFoundLater() throws {
    let store = try FootprintStore.inMemory(), token = try store.recognitionState().token
    try store.saveDetectedVisits([candidate()], pointCount: 1, token: token)
    try store.resolveVisits(key: candidate().geocodeKey, name: nagoya, token: token)
    try store.decideVisits(countryCode: "JP", city: "Nagoya", decision: .transit)
    let later = FootprintVisit(id: "later", startedAt: Date(timeIntervalSince1970: 900), endedAt: Date(timeIntervalSince1970: 9_000),
                               center: GeoPoint(latitude: 35.2, longitude: 136.9), hasStay: true)
    try store.saveDetectedVisits([candidate(), later], pointCount: 2, token: token)
    try store.resolveVisits(key: later.geocodeKey, name: nagoya, token: token)
    try store.saveDetectedVisits([candidate(), later], pointCount: 3, token: token)
    #expect(try store.visits().map(\.decision) == [.transit, .transit])
}
