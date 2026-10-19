import LedgerDomain
import XCTest
@testable import Nyatabi

final class TripActivityScheduleTests: XCTestCase {
    private let tokyo = "Asia/Tokyo"

    private func at(_ time: String, _ day: String = "2026-10-14") throws -> Date {
        try XCTUnwrap(LocalClock.instant(day, time, tokyo))
    }

    private func span(_ start: String, _ end: String, _ day: String = "2026-10-14") throws -> DateInterval {
        DateInterval(start: try at(start, day), end: try at(end, day))
    }

    private func today() throws -> [DateInterval] {
        [try span("08:00", "13:45"), try span("13:45", "19:30"), try span("19:30", "21:30")]
    }

    func testStartsTheCurrentSegmentAndSchedulesTheRestWithTomorrowsFirst() throws {
        let tomorrow = try span("07:00", "12:00", "2026-10-15")
        let plan = TripActivitySchedule.reconcile(today: try today(), tomorrow: tomorrow, existing: [], now: try at("09:00"), canSchedule: true, foreground: true)
        XCTAssertEqual(plan.startNow, try span("08:00", "13:45"))
        XCTAssertEqual(plan.schedule, [try span("13:45", "19:30"), try span("19:30", "21:30"), tomorrow])
        XCTAssertEqual(plan.end, [])
    }

    func testWithoutSchedulingOnlyTheCurrentSegmentStarts() throws {
        let plan = TripActivitySchedule.reconcile(today: try today(), tomorrow: nil, existing: [], now: try at("09:00"), canSchedule: false, foreground: true)
        XCTAssertEqual(plan.startNow, try span("08:00", "13:45"))
        XCTAssertEqual(plan.schedule, [])
    }

    func testBeforeTheDayStartsEverythingIsScheduled() throws {
        let plan = TripActivitySchedule.reconcile(today: try today(), tomorrow: nil, existing: [], now: try at("06:00"), canSchedule: true, foreground: true)
        XCTAssertNil(plan.startNow)
        XCTAssertEqual(plan.schedule, try today())
    }

    func testExistingSegmentsAreKeptAndStaleOnesEnd() throws {
        let stale = try span("13:00", "20:00")
        let plan = TripActivitySchedule.reconcile(today: try today(), tomorrow: nil, existing: [try span("08:00", "13:45"), stale],
                                                  now: try at("09:00"), canSchedule: true, foreground: true)
        XCTAssertNil(plan.startNow)
        XCTAssertEqual(plan.schedule, [try span("13:45", "19:30"), try span("19:30", "21:30")])
        XCTAssertEqual(plan.end, [stale])
    }

    func testFinishedSegmentsEnd() throws {
        let done = try span("08:00", "13:45")
        let plan = TripActivitySchedule.reconcile(today: try today(), tomorrow: nil, existing: [done], now: try at("14:00"), canSchedule: false, foreground: true)
        XCTAssertEqual(plan.end, [done])
        XCTAssertEqual(plan.startNow, try span("13:45", "19:30"))
    }

    func testSchedulingStaysUnderTheSystemLimit() throws {
        let many = try (0..<8).map { index in try span(String(format: "%02d:00", 10 + index), String(format: "%02d:00", 11 + index)) }
        let plan = TripActivitySchedule.reconcile(today: many, tomorrow: nil, existing: [], now: try at("09:00"), canSchedule: true, foreground: true)
        XCTAssertEqual(plan.schedule, Array(many.prefix(TripActivitySchedule.limit)))
    }

    func testDepartureReminderFiresInsideTheLeadWindowOnlyForTransport() throws {
        let stops = [TripStop(id: EntityID(rawValue: 1), kind: .meal, title: "lunch", start: try at("11:00")),
                     TripStop(id: EntityID(rawValue: 2), kind: .train, title: "train", start: try at("11:30"), end: try at("13:45"))]
        XCTAssertNil(TripActivitySchedule.departureReminder(stops, at: try at("11:10"), lead: 15 * 60))
        XCTAssertEqual(TripActivitySchedule.departureReminder(stops, at: try at("11:16"), lead: 15 * 60)?.id, EntityID(rawValue: 2))
        XCTAssertNil(TripActivitySchedule.departureReminder(stops, at: try at("11:31"), lead: 15 * 60))
    }

    func testBackgroundRunsKeepChangedSegmentsAndEndOnlyFinishedOnes() throws {
        let done = try span("08:00", "09:30")
        let changed = try span("09:30", "20:00")
        let plan = TripActivitySchedule.reconcile(today: try today(), tomorrow: nil, existing: [done, changed], now: try at("10:00"),
                                                  canSchedule: true, foreground: false)
        XCTAssertEqual(plan.end, [done])
        XCTAssertNil(plan.startNow)
        XCTAssertEqual(plan.schedule, [])
    }

    func testTheDayFinishesOnlyOnceItsLastSegmentHasEnded() throws {
        let last = try span("19:30", "21:30")
        XCTAssertFalse(TripActivitySchedule.finishesDay(last, dayEnd: try at("21:30"), now: try at("20:00")))
        XCTAssertTrue(TripActivitySchedule.finishesDay(last, dayEnd: try at("21:30"), now: try at("21:31")))
        XCTAssertFalse(TripActivitySchedule.finishesDay(try span("13:45", "19:30"), dayEnd: try at("21:30"), now: try at("21:31")))
    }

    func testAStillRunningDayFromYesterdayComesFirst() throws {
        let carry = TripActivityDay(start: try at("21:00", "2026-10-13"), end: try at("01:30"),
                                    segments: [try span("21:00", "23:59", "2026-10-13"), DateInterval(start: try at("23:59", "2026-10-13"), end: try at("01:30"))])
        let today = TripActivityDay(start: try at("08:00"), end: try at("21:30"), segments: try self.today())
        XCTAssertEqual(TripActivitySchedule.segments(carry: carry, today: today, now: try at("00:30")),
                       [DateInterval(start: try at("23:59", "2026-10-13"), end: try at("01:30"))] + (try self.today()))
    }

    func testRequestMarksAreForgottenWhenTheAppEndsTheActivity() throws {
        let segment = try span("08:00", "13:45", "2026-12-31")
        TripActivityLog.markRequested(segment)
        XCTAssertTrue(TripActivityLog.requested(segment))
        TripActivityLog.forget(segment)
        XCTAssertFalse(TripActivityLog.requested(segment))
    }

    func testFenceIdentifiersCarryTheRoleAndPlan() {
        let id = EntityID(rawValue: 42)
        XCTAssertEqual(TransitFence.parse(TransitFence.identifier(.destination, id)), TransitFence(role: .destination, plan: id))
        XCTAssertEqual(TransitFence.parse(TransitFence.identifier(.lodging, nil)), TransitFence(role: .lodging, plan: nil))
        XCTAssertNil(TransitFence.parse("origin"))
    }
}
