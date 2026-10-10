import XCTest
@testable import Nyatabi

final class GoogleMapsLinkTests: XCTestCase {
    func testReadsThePlaceNameAndPinFromAnExpandedLink() throws {
        let url = URL(string: "https://www.google.com/maps/place/Fushimi+Inari+Taisha/@34.9676945,135.7791876,17z/data=!3m1!4b1!4m6!3m5!1s0x60010f153d2e6d21:0x7b1aca1c753ae2e9!8m2!3d34.9676945!4d135.7791876")!
        let place = try XCTUnwrap(GoogleMapsLink.parse(url))
        XCTAssertEqual(place.name, "Fushimi Inari Taisha")
        XCTAssertEqual(place.latitude, 34.9676945)
        XCTAssertEqual(place.longitude, 135.7791876)
    }

    func testUsesTheViewportWhenThereIsNoPin() throws {
        let place = try XCTUnwrap(GoogleMapsLink.parse(URL(string: "https://www.google.com/maps/place/Kiyomizu-dera/@34.9948561,135.7850463,17z")!))
        XCTAssertEqual(place.name, "Kiyomizu-dera")
        XCTAssertEqual(place.latitude, 34.9948561)
    }

    func testReadsAQueryLink() throws {
        let place = try XCTUnwrap(GoogleMapsLink.parse(URL(string: "https://maps.google.com/?q=Nishiki+Market,+Kyoto")!))
        XCTAssertEqual(place.name, "Nishiki Market, Kyoto")
        XCTAssertNil(place.latitude)
    }

    func testRejectsDirections() {
        XCTAssertNil(GoogleMapsLink.parse(URL(string: "https://www.google.com/maps/dir/Kyoto+Station/Fushimi+Inari")!))
    }
}
