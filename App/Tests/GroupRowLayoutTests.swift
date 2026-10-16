import LedgerPersistence
import XCTest
@testable import Nyatabi

final class GroupRowLayoutTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute))!
    }

    func testTheFirstMessageAlwaysGetsATimeLabel() {
        XCTAssertNotNil(GroupRow.timeLabel(date(16, 18, 2), after: nil, calendar: calendar))
    }

    func testMessagesCloseTogetherShareOneLabel() {
        XCTAssertNil(GroupRow.timeLabel(date(16, 18, 16), after: date(16, 18, 2), calendar: calendar))
    }

    func testAQuarterHourGapStartsANewLabel() {
        XCTAssertNotNil(GroupRow.timeLabel(date(16, 18, 17), after: date(16, 18, 2), calendar: calendar))
    }

    func testANewDayStartsANewLabelEvenAfterAShortGap() {
        XCTAssertNotNil(GroupRow.timeLabel(date(17, 0, 1), after: date(16, 23, 59), calendar: calendar))
    }

    func testOnlyFailuresThatCanSucceedLaterOfferTryAgain() {
        XCTAssertTrue(GroupText.retryable("TIMEOUT"))
        XCTAssertTrue(GroupText.retryable("STORAGE_FULL"))
        XCTAssertFalse(GroupText.retryable("PAYLOAD_TOO_LARGE"))
        XCTAssertFalse(GroupText.retryable("NOT_MEMBER"))
        XCTAssertFalse(GroupText.retryable("NOT_FOUND"))
    }

    func testOnlyRemovedRemotePhotosCountAsDeleted() {
        let removed = GroupImage(sha256: "a", thumb: "a-thumb", thumbhash: "", width: 10, height: 10, deleted: true)
        let kept = GroupImage(sha256: "b", thumb: "b-thumb", thumbhash: "", width: 10, height: 10, deleted: nil)
        XCTAssertTrue(GroupRow.Picture.remote(removed).isDeleted)
        XCTAssertFalse(GroupRow.Picture.remote(kept).isDeleted)
    }
}
