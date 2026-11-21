import XCTest
@testable import Nyatabi

final class OutingActivityTests: XCTestCase {
    func testAShapeFitsTheUnitSquareKeepingItsProportions() {
        let shape = OutingShape.sample([(30.0, 120.0), (30.0, 120.02), (30.01, 120.02)], limit: 40)
        XCTAssertEqual(shape.count, 3)
        XCTAssertEqual(shape.map(\.x).max() ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(shape.map(\.x).min() ?? 1, 0, accuracy: 0.001)
        let height = (shape.map(\.y).max() ?? 0) - (shape.map(\.y).min() ?? 0)
        XCTAssertEqual(height, 0.5, accuracy: 0.05)
    }

    func testALongTrackIsThinnedToTheLimit() {
        let track: [(latitude: Double, longitude: Double)] = (0..<500).map { index in
            let step = Double(index)
            let wobble = Double(index % 7)
            return (latitude: 30.0 + step / 10_000, longitude: 120.0 + wobble / 10_000)
        }
        let shape = OutingShape.sample(track, limit: 40)
        XCTAssertLessThanOrEqual(shape.count, 40)
        XCTAssertGreaterThan(shape.count, 20)
    }

    func testNoTrackDrawsNothing() {
        XCTAssertTrue(OutingShape.sample([], limit: 40).isEmpty)
    }

    func testATripActivityFromBeforeOutingsStillDecodes() throws {
        let old = #"{"phase":"upcoming","spend":{"hidden":{}},"day":2,"dayCount":5}"#
        let state = try JSONDecoder().decode(TripActivityAttributes.ContentState.self, from: Data(old.utf8))
        XCTAssertEqual(state.day, 2)
        XCTAssertNil(state.outingMeters)
    }
}
