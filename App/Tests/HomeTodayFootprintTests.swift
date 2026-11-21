import LedgerDomain
import XCTest
@testable import Nyatabi

final class HomeTodayFootprintTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minutes: Double, _ latitude: Double) -> TrackPoint {
        TrackPoint(at: start.addingTimeInterval(minutes * 60), latitude: latitude, longitude: 120.15, accuracy: 10, source: .fine)
    }

    func testNothingShowsWithoutATrackOrAnOuting() {
        XCTAssertNil(HomeTodayFootprint.make(points: [], stays: 0, outing: nil))
    }

    func testATrackTodayShowsItsDistanceAndStays() throws {
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [point(0, 30.25), point(30, 30.26)], stays: 2, outing: nil))
        XCTAssertEqual(card.meters, 1_112, accuracy: 5)
        XCTAssertEqual(card.stays, 2)
        XCTAssertFalse(card.isRecording)
    }

    func testWhileRecordingTheDistanceCountsOnlyTheOuting() throws {
        let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start.addingTimeInterval(20 * 60), endsAt: nil)
        let points = [point(0, 30.25), point(10, 30.26), point(25, 30.26), point(40, 30.27)]
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: points, stays: 0, outing: outing))
        XCTAssertEqual(card.meters, 1_112, accuracy: 5)
    }

    func testAnIdleCardOffersToStartAnOuting() throws {
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [point(0, 30.25), point(30, 30.26)], stays: 0, outing: nil, canStart: true))
        XCTAssertEqual(card.action, .start)
        let fine = try XCTUnwrap(HomeTodayFootprint.make(points: [point(0, 30.25), point(30, 30.26)], stays: 0, outing: nil, canStart: false))
        XCTAssertNil(fine.action)
    }

    func testARecordingCardOffersToStop() throws {
        let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start, endsAt: nil)
        XCTAssertEqual(try XCTUnwrap(HomeTodayFootprint.make(points: [], stays: 0, outing: outing, canStart: true)).action, .stop)
    }

    func testAWatchRecordingShowsAsRecordingWithoutAPhoneStop() throws {
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [point(0, 30.25), point(30, 30.26)], stays: 0, outing: nil, watchSince: start, canStart: true))
        XCTAssertTrue(card.isRecording)
        XCTAssertEqual(card.recordingSince, start)
        XCTAssertNil(card.action)
    }

    func testAnOutingShowsEvenBeforeTheFirstPoint() throws {
        let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start, endsAt: nil)
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [], stays: 0, outing: outing))
        XCTAssertTrue(card.isRecording)
        XCTAssertEqual(card.recordingSince, start)
    }
}
