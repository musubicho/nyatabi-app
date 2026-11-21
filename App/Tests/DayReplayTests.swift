import LedgerDomain
import XCTest
@testable import Nyatabi

final class DayReplayTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minute: Double, _ source: TrackSource) -> TrackPoint {
        TrackPoint(at: start.addingTimeInterval(minute * 60), latitude: 30, longitude: 120 + minute / 1_000, accuracy: 10, source: source)
    }

    private func minutes(_ from: Double, _ to: Double) -> DateInterval {
        DateInterval(start: start.addingTimeInterval(from * 60), end: start.addingTimeInterval(to * 60))
    }

    func testASelectedSegmentReplaysItsOwnPoints() {
        let points = [point(0, .coarse), point(10, .fine), point(20, .fine), point(30, .fine), point(40, .coarse)]
        XCTAssertEqual(DayReplay.range(selected: minutes(5, 25), points: points), minutes(10, 20))
    }

    func testWithoutASelectionTheLatestFineStretchReplays() {
        let points = [point(0, .fine), point(5, .fine), point(60, .coarse), point(200, .fine), point(210, .watch), point(220, .fine), point(230, .coarse)]
        XCTAssertEqual(DayReplay.range(selected: nil, points: points), minutes(200, 220))
    }

    func testAFineStretchBrokenByALongGapEndsAtTheGap() {
        let points = [point(0, .fine), point(10, .fine), point(100, .fine), point(110, .fine)]
        XCTAssertEqual(DayReplay.range(selected: nil, points: points), minutes(100, 110))
    }

    func testACoarseOnlyDayReplaysEverything() {
        let points = [point(0, .coarse), point(60, .visit), point(90, .coarse)]
        XCTAssertEqual(DayReplay.range(selected: nil, points: points), minutes(0, 90))
    }

    func testASelectionWithFewerThanTwoPointsFallsBack() {
        let points = [point(0, .fine), point(10, .fine), point(50, .coarse)]
        XCTAssertEqual(DayReplay.range(selected: minutes(40, 60), points: points), minutes(0, 10))
    }

    func testNothingReplaysWithASinglePoint() {
        XCTAssertNil(DayReplay.range(selected: nil, points: [point(0, .fine)]))
    }
}
