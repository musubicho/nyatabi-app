import LedgerDomain
import XCTest
@testable import Nyatabi

final class FootprintShareSceneTests: XCTestCase {
    private func scene(points: [TrackPoint] = [], visited: [GeoPoint] = []) -> FootprintShareScene {
        FootprintShareScene(kind: .range, title: "", detail: "", points: points, stamps: [], zones: [], visited: visited,
                            timeZone: .current, regionCountry: nil)
    }

    func testRangeWithNoTrackOrPlacesHasNothingToDraw() {
        XCTAssertTrue(scene().isEmpty)
    }

    func testAPointOrAVisitedPlaceIsEnoughToDraw() {
        let point = TrackPoint(at: .now, latitude: 35, longitude: 135.7, accuracy: 10, source: .fine)
        XCTAssertFalse(scene(points: [point]).isEmpty)
        XCTAssertFalse(scene(visited: [point.point]).isEmpty)
    }
}
