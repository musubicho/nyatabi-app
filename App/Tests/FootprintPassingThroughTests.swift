import LedgerDomain
import XCTest
@testable import Nyatabi

final class FootprintPassingThroughTests: XCTestCase {
    func testACityWithOnlyPassingThroughRecordsIsListedSeparately() {
        let data = FootprintBrowserData(visits: [visit("a", "Nagoya", .transit), visit("b", "Kyoto", .visited), visit("c", "Kyoto", .transit)])
        XCTAssertEqual(data.transitCities(in: nil).map(\.city), ["Nagoya"])
        XCTAssertTrue(data.isTransit("JP|Nagoya"))
        XCTAssertFalse(data.isTransit("JP|Kyoto"))
    }

    func testAPassingThroughCityKeepsItsStaysAndDays() {
        let data = FootprintBrowserData(visits: [visit("a", "Nagoya", .transit)])
        XCTAssertEqual(data.stays(cityID: "JP|Nagoya", range: nil).count, 1)
        XCTAssertEqual(data.days(cityID: "JP|Nagoya", range: nil), ["1970-01-01"])
        XCTAssertEqual(data.place("JP|Nagoya")?.city, "Nagoya")
    }

    func testAVisitedCityCountsTheDaysItWasOnlyPassedThrough() {
        var passing = visit("b", "Kyoto", .transit)
        passing.startedAt = Date(timeIntervalSince1970: 90_000)
        passing.endedAt = Date(timeIntervalSince1970: 90_000)
        let data = FootprintBrowserData(visits: [visit("a", "Kyoto", .visited), passing])
        XCTAssertEqual(data.passingThroughDays(cityID: "JP|Kyoto", range: nil), 1)
        XCTAssertEqual(data.passingThroughDays(cityID: "JP|Kyoto", range: DateInterval(start: Date(timeIntervalSince1970: 31_536_000), end: Date(timeIntervalSince1970: 63_072_000))), 0)
    }

    @MainActor
    func testAPassingThroughCityIsPinnedOnBothMaps() {
        let controller = FootprintBrowserViewController()
        controller.data.visits = [visit("a", "Nagoya", .transit)]
        controller.renderPlacesMap([])
        XCTAssertEqual(controller.mapView.annotations.compactMap { ($0 as? FootprintCityAnnotation)?.kind }, [.transit])
        controller.renderCityMap("JP|Nagoya")
        XCTAssertEqual(controller.mapView.annotations.compactMap { ($0 as? FootprintCityAnnotation)?.kind }, [.transit])
    }

    private func visit(_ id: String, _ city: String, _ decision: FootprintVisit.Decision) -> FootprintVisit {
        FootprintVisit(id: id, startedAt: Date(timeIntervalSince1970: 3_600), endedAt: Date(timeIntervalSince1970: 7_200),
                       center: GeoPoint(latitude: 35, longitude: 136), hasStay: decision == .visited,
                       countryCode: "JP", city: city, timeZoneIdentifier: "UTC", decision: decision)
    }
}
