import LedgerDomain
import XCTest
@testable import Nyatabi

final class DayTrackStyleTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minute: Double, _ source: TrackSource, segment: String? = nil) -> TrackPoint {
        TrackPoint(at: start.addingTimeInterval(minute * 60), latitude: 30 + minute / 1_000, longitude: 120, accuracy: 10, source: source, segmentID: segment)
    }

    func testFineAndCoarseStretchesBecomeSeparateRunsThatTouch() {
        let runs = DayTrackStyle.runs([point(0, .coarse), point(10, .coarse), point(20, .fine), point(21, .watch), point(30, .visit)])
        XCTAssertEqual(runs.map(\.fine), [false, true, false])
        XCTAssertEqual(runs[0].points.count, 3)
        XCTAssertEqual(runs[0].points.last, runs[1].points.first)
        XCTAssertEqual(runs[1].points.last, runs[2].points.first)
    }

    func testWorkoutAndImportedPointsCountAsFine() {
        XCTAssertEqual(DayTrackStyle.runs([point(0, .workout), point(1, .imported)]).map(\.fine), [true])
    }

    func testABreakInTheRecordingStartsAFreshRunWithoutAJoin() {
        let runs = DayTrackStyle.runs([point(0, .fine), point(1, .fine), point(2, .fine, segment: "w1"), point(3, .fine, segment: "w1")])
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs[1].points.count, 2)
    }

    func testOnlyStaysOfFifteenMinutesOrMoreGetALabel() {
        XCTAssertTrue(DayTimelineLayout.showsLabel(kind: .stay, duration: 15 * 60))
        XCTAssertFalse(DayTimelineLayout.showsLabel(kind: .stay, duration: 14 * 60))
        XCTAssertFalse(DayTimelineLayout.showsLabel(kind: .move, duration: 3_600))
    }

    func testNeighboursSkipGaps() {
        let kinds: [FootprintSegment.Kind] = [.stay, .gap, .move, .stay]
        XCTAssertEqual(DayTimelineLayout.neighbours(of: 2, in: kinds).previous, 0)
        XCTAssertEqual(DayTimelineLayout.neighbours(of: 2, in: kinds).next, 3)
        XCTAssertNil(DayTimelineLayout.neighbours(of: 0, in: kinds).previous)
        XCTAssertNil(DayTimelineLayout.neighbours(of: 3, in: kinds).next)
    }
}
