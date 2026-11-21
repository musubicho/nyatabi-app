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

    func testAnOutingShowsEvenBeforeTheFirstPoint() throws {
        let outing = ManualSession(id: EntityID(), ledgerId: nil, startsAt: start, endsAt: nil)
        let card = try XCTUnwrap(HomeTodayFootprint.make(points: [], stays: 0, outing: outing))
        XCTAssertTrue(card.isRecording)
        XCTAssertEqual(card.recordingSince, start)
    }
}
