import Foundation
import LedgerDomain
import Testing

private func fix(_ minute: Double, _ lat: Double = 35) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: minute * 60), latitude: lat, longitude: 135, accuracy: 20, source: .imported)
}

@Test func aSustainedClusterHasStayEvidenceButASparseGapDoesNot() {
    let stayed = FootprintVisitDetector.detect([fix(0), fix(10, 35.0001), fix(20)])
    #expect(stayed.count == 1)
    #expect(stayed.allSatisfy { $0.hasStay })
    let sparse = FootprintVisitDetector.detect([fix(0), fix(200), fix(400)])
    #expect(sparse.allSatisfy { !$0.hasStay })
}

@Test func travelingThroughACellDoesNotEstablishAStay() {
    let visits = FootprintVisitDetector.detect([fix(0, 35), fix(1, 35.02), fix(2, 35.04), fix(3, 35.06)])
    #expect(visits.allSatisfy { !$0.hasStay })
}

@Test func continuousStationaryRecordingRetainsEveryRecordedDay() {
    let points = (0..<3 * 24 * 6).map { fix(Double($0 * 10)) }
    let visits = FootprintVisitDetector.detect(points)
    #expect(Set(visits.flatMap(\.dates)).count == 3)
}

@Test func cityCountsDoNotFillTheYearsBetweenTwoActualArrivals() {
    let first = Date(timeIntervalSince1970: 0), last = Date(timeIntervalSince1970: 200 * 3_600)
    let city = LifetimeCity(countryCode: "JP", city: "Kyoto", firstAt: first, lastAt: last, center: GeoPoint(latitude: 35, longitude: 135))
    let range = DateInterval(start: Date(timeIntervalSince1970: 50 * 3_600), end: Date(timeIntervalSince1970: 100 * 3_600))
    let result = FootprintInsights.make(points: [], trips: [], places: [], cities: [city], range: range, timeZone: .gmt)
    #expect(result.cities == 0)
    #expect(result.countries == 0)
}

@Test func anotherCitySeparatesTwoVisitsEvenWithinADay() {
    func visit(_ id: String, _ name: String, _ hour: Double) -> FootprintVisit {
        FootprintVisit(id: id, startedAt: Date(timeIntervalSince1970: hour * 3_600), endedAt: Date(timeIntervalSince1970: hour * 3_600),
                       center: GeoPoint(latitude: 35, longitude: 135), hasStay: true, countryCode: "JP", city: name, decision: .visited)
    }
    let visits = [visit("a", "Kyoto", 1), visit("b", "Osaka", 4), visit("c", "Kyoto", 8)]
    #expect(FootprintCityStay.group(visits, cityID: "JP|Kyoto").count == 2)
}

@Test func visitYearUsesTheRecordedPlacesLocalDate() throws {
    let at = try #require(ISO8601DateFormatter().date(from: "2025-12-31T16:30:00Z"))
    let visit = FootprintVisit(id: "new-year", startedAt: at, endedAt: at, center: GeoPoint(latitude: 35, longitude: 135),
                               hasStay: true, countryCode: "JP", city: "Kyoto", timeZoneIdentifier: "Asia/Tokyo", decision: .visited)
    #expect(visit.isRecorded(inYear: 2026))
    #expect(!visit.isRecorded(inYear: 2025))
}

@Test func overlappingEvidenceDoesNotShortenARecordedVisit() {
    let start = Date(timeIntervalSince1970: 0)
    let long = FootprintVisit(id: "long", startedAt: start, endedAt: start.addingTimeInterval(24 * 3_600),
                              center: GeoPoint(latitude: 35, longitude: 135), hasStay: true, countryCode: "JP", city: "Kyoto", decision: .visited)
    var short = long
    short.id = "short"
    short.startedAt = start.addingTimeInterval(3_600)
    short.endedAt = start.addingTimeInterval(2 * 3_600)
    #expect(FootprintCityStay.group([long, short], cityID: "JP|Kyoto").first?.last == long.endedAt)
}

@Test func passingThroughVisitsGroupOnlyWhenAskedFor() {
    let at = Date(timeIntervalSince1970: 0)
    let visit = FootprintVisit(id: "pass", startedAt: at, endedAt: at, center: GeoPoint(latitude: 35, longitude: 136),
                               hasStay: false, countryCode: "JP", city: "Nagoya", decision: .transit)
    #expect(FootprintCityStay.group([visit], cityID: "JP|Nagoya").isEmpty)
    #expect(FootprintCityStay.group([visit], cityID: "JP|Nagoya", decision: .transit).count == 1)
}
