import XCTest
@testable import Nyatabi

final class FootprintDateTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private var thisYear: Int { calendar.component(.year, from: .now) }

    private func noon(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(timeZone: .current, year: year, month: month, day: day, hour: 12))!
    }

    private func key(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    func testADateFromAnEarlierYearShowsItsYearOnAMultiYearScreen() {
        XCTAssertTrue(FootprintFormat.date(noon(thisYear - 2, 3, 3)).contains(String(thisYear - 2)))
    }

    func testADateFromThisYearLeavesTheYearOutOnAMultiYearScreen() {
        XCTAssertFalse(FootprintFormat.date(noon(thisYear, 1, 3)).contains(String(thisYear)))
    }

    func testAScreenScopedToOneYearLeavesThatYearOut() {
        XCTAssertFalse(FootprintFormat.date(noon(thisYear - 2, 3, 3), scope: thisYear - 2).contains(String(thisYear - 2)))
    }

    func testADayInTheReviewListShowsAnEarlierYear() {
        XCTAssertTrue(FootprintFormat.day(key(thisYear - 2, 3, 3)).contains(String(thisYear - 2)))
        XCTAssertFalse(FootprintFormat.day(key(thisYear, 1, 3)).contains(String(thisYear)))
    }

    func testARangeInsideAnEarlierYearShowsItsYear() {
        let text = FootprintFormat.days([key(thisYear - 2, 3, 3), key(thisYear - 2, 3, 8)])
        XCTAssertTrue(text.contains(String(thisYear - 2)))
    }

    func testATripSpanAcrossNewYearShowsBothYears() {
        let text = FootprintFormat.span(from: noon(thisYear - 1, 12, 30), to: noon(thisYear, 1, 2))
        XCTAssertTrue(text.contains(String(thisYear - 1)))
        XCTAssertTrue(text.contains(String(thisYear)))
    }

    func testATripSpanWithinOneYearLeavesTheYearOut() {
        XCTAssertFalse(FootprintFormat.span(from: noon(thisYear - 2, 3, 3), to: noon(thisYear - 2, 3, 8)).contains(String(thisYear - 2)))
    }
}
