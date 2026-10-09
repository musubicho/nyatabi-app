import LedgerDomain
import MapKit
import XCTest
@testable import Nyatabi

@MainActor
final class AppleMapsLinkTests: XCTestCase {
    func testModernPlaceAndLegacyNamedPinKeepExactCoordinates() throws {
        for text in ["https://maps.apple.com/place?name=Tokyo%20Station&coordinate=35.6812,139.7671&place-id=I123",
                     "http://maps.apple.com/?q=Tokyo+Station&ll=35.6812,139.7671"] {
            guard case .place(let place) = try AppleMapsLink.parse(XCTUnwrap(URL(string: text))) else { return XCTFail("Expected a place") }
            XCTAssertEqual(place.name, "Tokyo Station")
            XCTAssertEqual(place.latitude, 35.6812)
            XCTAssertEqual(place.longitude, 139.7671)
        }
    }

    func testLiteralPlusAndUnicodeNamesAreNotChanged() throws {
        let url = try XCTUnwrap(URL(string: "https://maps.apple.com/place?name=A%2BB%20%E6%9D%B1%E4%BA%AC&coordinate=35,139"))
        guard case .place(let place) = try AppleMapsLink.parse(url) else { return XCTFail("Expected a place") }
        XCTAssertEqual(place.name, "A+B 東京")
    }

    func testShortLinksNeedExpansionAndPlaceIDsCanBeResolvedWithoutCoordinates() throws {
        XCTAssertEqual(try AppleMapsLink.parse(XCTUnwrap(URL(string: "https://maps.apple/p/Example"))), .shortLink)
        guard case .place(let place) = try AppleMapsLink.parse(XCTUnwrap(URL(string: "https://maps.apple.com/place?place-id=I123"))) else { return XCTFail("Expected a place") }
        XCTAssertEqual(place.identifier, "I123")
        XCTAssertNil(place.latitude)
    }

    func testSearchRoutesViewportsAndInvalidCoordinatesAreNotLocations() throws {
        for text in ["https://maps.apple.com/search?query=coffee", "https://maps.apple.com/?q=coffee",
                     "https://maps.apple.com/directions?destination=Tokyo", "https://maps.apple.com/?daddr=Tokyo&ll=35,139&q=Tokyo",
                     "https://maps.apple.com/?ll=35,139", "https://maps.apple.com/frame?center=35,139",
                     "https://maps.apple.com/place?coordinate=nan,139", "https://maps.apple.com/place?coordinate=35,181",
                     "https://maps.apple.com/place?coordinate=35,139&coordinate=36,140", "https://maps.apple.com/place?place-id=my-location",
                     "https://maps.apple.com.evil.test/place?coordinate=35,139", "https://evil.test/maps.apple.com/place?coordinate=35,139",
                     "https://maps.apple.com@evil.test/place?coordinate=35,139"] {
            XCTAssertThrowsError(try AppleMapsLink.parse(XCTUnwrap(URL(string: text))), text)
        }
    }

    func testLinkDetectionPreservesSurroundingTextAndUTF16Ranges() throws {
        let text = "看看🌸 https://maps.apple.com/place?name=Park&coordinate=35,139 然后去 https://example.com"
        let links = AppleMapsLink.links(in: text)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual((text as NSString).substring(with: try XCTUnwrap(links.first?.range)), links.first?.url.absoluteString)
    }

    func testMatchingDoesNotMergeDifferentVenuesAtTheSameCoordinate() {
        let one = Candidate(name: "Cafe", latitude: 35, longitude: 139, providerId: "a")
        XCTAssertTrue(one.representsSamePlace(as: Candidate(name: "Renamed cafe", latitude: 36, longitude: 140, providerId: "a")))
        XCTAssertFalse(one.representsSamePlace(as: Candidate(name: "Cafe", latitude: 35, longitude: 139, providerId: "b")))
        XCTAssertFalse(one.representsSamePlace(as: Candidate(name: "Hotel", latitude: 35, longitude: 139)))
    }

    func testAttachedPlacesAcrossDateLineKeepAUsefulMapViewport() throws {
        for longitudes in [[179.8, -179.8], [180, -180]] {
            let rect = try XCTUnwrap(JourneyMapCamera.rect(for: [CLLocationCoordinate2D(latitude: -16, longitude: longitudes[0]),
                                                              CLLocationCoordinate2D(latitude: -16.1, longitude: longitudes[1])]))
            XCTAssertLessThan(rect.width, MKMapRect.world.width / 100)
        }
    }

    func testNearbyAttachedPlacesKeepBothMarkersInTheViewport() throws {
        let coordinates = [CLLocationCoordinate2D(latitude: 35.6812, longitude: 139.7671), CLLocationCoordinate2D(latitude: 35.7148, longitude: 139.7730)]
        let rect = try XCTUnwrap(JourneyMapCamera.rect(for: coordinates))
        XCTAssertLessThan(rect.width, MKMapRect.world.width / 100)
        XCTAssertTrue(coordinates.allSatisfy { rect.contains(MKMapPoint($0)) })
    }
}
