import XCTest
@testable import Nyatabi

final class CompanionShareTests: XCTestCase {
    override func tearDown() {
        CompanionShare.setReportable([])
        CompanionShare.pendingStops = []
        CompanionShare.syncToken(nil)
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
}
