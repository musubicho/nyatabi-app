import LedgerDomain
import XCTest
@testable import Nyatabi

final class HomeTodayFootprintTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minutes: Double, _ latitude: Double) -> TrackPoint {
        TrackPoint(at: start.addingTimeInterval(minutes * 60), latitude: latitude, longitude: 120.15, accuracy: 10, source: .fine)
    }

    func testNothingShowsWithoutATrackOrAnOuting() {
        XCTAssertNil(HomeTodayFootprint.make(points: [], outing: nil))
    }

    func testATrackWithoutARecordingShowsNoCard() {
        XCTAssertNil(HomeTodayFootprint.make(points: [point(0, 30.25), point(30, 30.26)], outing: nil))
    }

    func testWhileRecordingTheDistanceCountsOnlyTheOuting() throws {
        let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start.addingTimeInterval(20 * 60), endsAt: nil)
        let points = [point(0, 30.25), point(10, 30.26), point(25, 30.26), point(40, 30.27)]
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: points, outing: outing))
        XCTAssertEqual(card.meters, 1_112, accuracy: 5)
        XCTAssertFalse(card.onWatch)
    }

    func testAWatchRecordingShowsWithoutAPhoneStop() throws {
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [point(0, 30.25), point(30, 30.26)], outing: nil, watchSince: start))
        XCTAssertEqual(card.recordingSince, start)
        XCTAssertEqual(card.meters, 1_112, accuracy: 5)
        XCTAssertTrue(card.onWatch)
    }

    func testAnOutingShowsEvenBeforeTheFirstPoint() throws {
        let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start, endsAt: nil)
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [], outing: outing))
        XCTAssertEqual(card.recordingSince, start)
    }
}
