import HealthKit
import LedgerDomain
import XCTest
@testable import Nyatabi

final class WorkoutRouteImporterTests: XCTestCase {
    func testOutdoorWalksRunsHikesAndRidesAreRead() {
        XCTAssertEqual(WorkoutRouteImporter.kind(for: .walking, indoor: false), .walk)
        XCTAssertEqual(WorkoutRouteImporter.kind(for: .running, indoor: false), .run)
        XCTAssertEqual(WorkoutRouteImporter.kind(for: .hiking, indoor: false), .hike)
        XCTAssertEqual(WorkoutRouteImporter.kind(for: .cycling, indoor: false), .cycle)
    }

    func testIndoorAndOtherWorkoutsAreSkipped() {
        XCTAssertNil(WorkoutRouteImporter.kind(for: .walking, indoor: true))
        XCTAssertNil(WorkoutRouteImporter.kind(for: .swimming, indoor: false))
        XCTAssertNil(WorkoutRouteImporter.kind(for: .yoga, indoor: false))
    }

    func testTheFirstSyncLooksBackThirtyDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(WorkoutRouteImporter.since(hasAnchor: false, now: now), now.addingTimeInterval(-30 * 86_400))
        XCTAssertNil(WorkoutRouteImporter.since(hasAnchor: true, now: now))
    }
}
