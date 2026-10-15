import LedgerDomain
import MapKit
import XCTest
@testable import Nyatabi

@MainActor
final class FootprintPinUpdateTests: XCTestCase {
    func testRecognitionUpdatesKeepExistingPinsAndOnlyAddNewLocations() throws {
        let controller = FootprintBrowserViewController()
        controller.data.visits = [visit("first", latitude: 35)]
        controller.renderCityMap("JP|Kyoto")
        let original = try XCTUnwrap(controller.mapView.annotations.first as? FootprintCityAnnotation)
        original.hasAppeared = true

        for _ in 0..<5 { controller.renderCityMap("JP|Kyoto") }
        XCTAssertTrue(controller.mapView.annotations.first === original)
        XCTAssertTrue(original.hasAppeared)

        controller.data.visits = [visit("first", latitude: 35.001), visit("second", latitude: 35.02)]
        controller.renderCityMap("JP|Kyoto")
        XCTAssertEqual(controller.mapView.annotations.count, 2)
        XCTAssertTrue(controller.mapView.annotations.contains { $0 === original })
        XCTAssertEqual(original.coordinate.latitude, 35.001)
        XCTAssertTrue(original.hasAppeared)
    }

    func testRapidFilteringRemovesModelsImmediatelyAndDoesNotDuplicatePins() throws {
        let controller = FootprintBrowserViewController()
        controller.data.visits = [visit("first", latitude: 35)]
        controller.renderCityMap("JP|Kyoto")
        let original = try XCTUnwrap(controller.mapView.annotations.first as? FootprintCityAnnotation)
        original.hasAppeared = true
        controller.renderCityMap("JP|Osaka")
        XCTAssertTrue(controller.mapView.annotations.isEmpty)
        controller.renderCityMap("JP|Kyoto")
        let restored = try XCTUnwrap(controller.mapView.annotations.first as? FootprintCityAnnotation)
        XCTAssertEqual(controller.mapView.annotations.count, 1)
        XCTAssertFalse(restored === original)
        XCTAssertFalse(restored.hasAppeared)
    }

    private func visit(_ id: String, latitude: Double) -> FootprintVisit {
        FootprintVisit(id: id, startedAt: Date(timeIntervalSince1970: 100), endedAt: Date(timeIntervalSince1970: 200),
                       center: GeoPoint(latitude: latitude, longitude: 135), hasStay: true,
                       countryCode: "JP", city: "Kyoto", timeZoneIdentifier: "Asia/Tokyo", decision: .visited)
    }
}
