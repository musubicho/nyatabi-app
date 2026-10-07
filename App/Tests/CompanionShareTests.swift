import CoreLocation
import XCTest
@testable import Nyatabi

final class CompanionShareTests: XCTestCase {
    override func tearDown() {
        CompanionShare.setReportable([])
        CompanionShare.pendingStops = []
        CompanionShare.syncToken(nil)
        CompanionShare.setDirectory(people: [:], trips: [:])
    }

    func testOnlyTripsTheAppPublishedAsReportableCanBeLocated() {
        CompanionShare.setReportable(["1"])
        XCTAssertTrue(CompanionShare.isReportable("1"))
        XCTAssertFalse(CompanionShare.isReportable("2"))
        CompanionShare.setReportable([])
        XCTAssertFalse(CompanionShare.isReportable("1"))
    }

    func testTheMirroredTokenFollowsTheRelayToken() {
        CompanionShare.syncToken("first")
        XCTAssertEqual(CompanionShare.token(), "first")
        CompanionShare.syncToken("second")
        XCTAssertEqual(CompanionShare.token(), "second")
        CompanionShare.syncToken(nil)
        XCTAssertNil(CompanionShare.token())
    }

    func testStopsWaitUntilTheServerConfirmsThem() {
        CompanionShare.pendingStops = ["1", "2"]
        CompanionShare.pendingStops.remove("1")
        XCTAssertEqual(CompanionShare.pendingStops, ["2"])
    }

    func testOnlyFreshFixesThatMovedOrAgedAreReported() {
        let now = Date()
        func fix(_ latitude: Double, at: Date) -> CLLocation {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 135.5), altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1, timestamp: at)
        }
        XCTAssertTrue(CompanionLocations.shouldReport(fix(34.68, at: now), last: nil, now: now))
        XCTAssertFalse(CompanionLocations.shouldReport(fix(34.68, at: now.addingTimeInterval(-6 * 86_400)), last: nil, now: now))
        let last = (location: fix(34.68, at: now.addingTimeInterval(-60)), at: now.addingTimeInterval(-60))
        XCTAssertFalse(CompanionLocations.shouldReport(fix(34.6801, at: now), last: last, now: now))
        XCTAssertTrue(CompanionLocations.shouldReport(fix(34.70, at: now), last: last, now: now))
    }

    func testTheExtensionCanNameWhoAskedAndForWhichTrip() {
        CompanionShare.setDirectory(people: ["7": "neko"], trips: ["1": "Osaka"])
        XCTAssertEqual(CompanionShare.personName("7"), "neko")
        XCTAssertEqual(CompanionShare.tripName("1"), "Osaka")
        XCTAssertNil(CompanionShare.personName("8"))
    }

    func testAnOpenMapReportsEveryFiveSecondsWhereverYouAre() {
        let now = Date()
        let here = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 34.68, longitude: 135.5), altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1, timestamp: now)
        XCTAssertFalse(CompanionLocations.shouldReport(here, last: (here, now.addingTimeInterval(-3)), now: now, live: true))
        XCTAssertTrue(CompanionLocations.shouldReport(here, last: (here, now.addingTimeInterval(-6)), now: now, live: true))
        XCTAssertFalse(CompanionLocations.shouldReport(here, last: (here, now.addingTimeInterval(-6)), now: now, live: false))
    }
}
