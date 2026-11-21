import LedgerDomain
import XCTest
@testable import Nyatabi

final class DayTimelineLayoutTests: XCTestCase {
    private let midnight = Date(timeIntervalSince1970: 1_800_000_000)

    private func hours(_ value: Double) -> Date { midnight.addingTimeInterval(value * 3_600) }

    private var day: DateInterval { DateInterval(start: midnight, duration: 86_400) }

    func testTodaySpansFromMidnightToNowAndShowsTheLastFourHours() {
        let span = DayTimelineLayout.span(segments: [DateInterval(start: hours(8), end: hours(9))], day: day, now: hours(15.5))
        XCTAssertEqual(span, DateInterval(start: midnight, end: hours(15.5)))
        XCTAssertEqual(DayTimelineLayout.visibleFraction(span: span, today: true), 4 / 15.5, accuracy: 0.0001)
    }

    func testAPastDaySpansItsRecordedHoursAndShowsThemAll() {
        let segments = [DateInterval(start: hours(7), end: hours(9)), DateInterval(start: hours(9), end: hours(19))]
        let span = DayTimelineLayout.span(segments: segments, day: day, now: hours(48))
        XCTAssertEqual(span, DateInterval(start: hours(7), end: hours(19)))
        XCTAssertEqual(DayTimelineLayout.visibleFraction(span: span, today: false), 1)
    }

    func testAnEmptyPastDayFallsBackToTheWholeDay() {
        XCTAssertEqual(DayTimelineLayout.span(segments: [], day: day, now: hours(48)), day)
    }

    func testBarsArePlacedAsFractionsOfTheSpanAndClipped() {
        let span = DateInterval(start: hours(10), end: hours(14))
        let bars = DayTimelineLayout.bars([DateInterval(start: hours(8), end: hours(11)), DateInterval(start: hours(12), end: hours(13))], span: span)
        XCTAssertEqual(bars.map(\.index), [0, 1])
        XCTAssertEqual(bars[0].x, 0, accuracy: 0.0001)
        XCTAssertEqual(bars[0].width, 0.25, accuracy: 0.0001)
        XCTAssertEqual(bars[1].x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(bars[1].width, 0.25, accuracy: 0.0001)
    }

    func testSegmentsOutsideTheSpanAreDropped() {
        let span = DateInterval(start: hours(10), end: hours(14))
        XCTAssertTrue(DayTimelineLayout.bars([DateInterval(start: hours(15), end: hours(16))], span: span).isEmpty)
    }
}
