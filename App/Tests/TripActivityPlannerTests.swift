import LedgerDomain
import XCTest
@testable import Nyatabi

final class TripActivityPlannerTests: XCTestCase {
    private let tokyo = "Asia/Tokyo"
    private let day = "2026-10-14"

    private func at(_ time: String) throws -> Date {
        try XCTUnwrap(LocalClock.instant(day, time, tokyo))
    }

    private func stop(_ id: Int64, _ kind: PlanKind, _ start: String, _ end: String? = nil) throws -> TripStop {
        TripStop(id: EntityID(rawValue: id), kind: kind, title: "\(kind.rawValue) \(id)", start: try at(start), end: try end.map(at))
    }

    private func kyotoDay() throws -> [TripStop] {
        [try stop(1, .other, "10:00"), try stop(2, .train, "11:30", "13:45"), try stop(3, .meal, "14:30"),
         try stop(4, .sight, "17:00"), try stop(5, .meal, "19:30")]
    }

    private func moment(_ stops: [TripStop], _ time: String, _ facts: TransitFacts = TransitFacts()) throws -> TripActivityMoment {
        TripActivityPlanner.moment(stops, at: try at(time), facts: facts)
    }

    func testDaySplitsAtTransportArrival() throws {
        let plan = try XCTUnwrap(TripActivityPlanner.day(try kyotoDay()))
        XCTAssertEqual(plan.start, try at("08:00"))
        XCTAssertEqual(plan.end, try at("21:30"))
        XCTAssertEqual(plan.segments, [DateInterval(start: try at("08:00"), end: try at("13:45")),
                                       DateInterval(start: try at("13:45"), end: try at("19:30")),
                                       DateInterval(start: try at("19:30"), end: try at("21:30"))])
    }

    func testDayWithoutStopsIsNil() {
        XCTAssertNil(TripActivityPlanner.day([]))
    }

    func testLongSegmentsSplitAtAStopStartWithinSevenAndAHalfHours() throws {
        let stops = [try stop(1, .sight, "06:00"), try stop(2, .sight, "09:00"), try stop(3, .meal, "12:00"),
                     try stop(4, .sight, "15:00"), try stop(5, .meal, "18:00")]
        let plan = try XCTUnwrap(TripActivityPlanner.day(stops))
        XCTAssertEqual(plan.segments, [DateInterval(start: try at("04:00"), end: try at("09:00")),
                                       DateInterval(start: try at("09:00"), end: try at("15:00")),
                                       DateInterval(start: try at("15:00"), end: try at("20:00"))])
    }

    func testDayRunsUntilALateArrivalAndSplitsWithoutAStopAtTheCap() throws {
        let plan = try XCTUnwrap(TripActivityPlanner.day([try stop(1, .sight, "09:00"), try stop(2, .flight, "20:00", "23:30")]))
        XCTAssertEqual(plan.end, try at("23:30"))
        XCTAssertEqual(plan.segments, [DateInterval(start: try at("07:00"), end: try at("09:00")),
                                       DateInterval(start: try at("09:00"), end: try at("16:30")),
                                       DateInterval(start: try at("16:30"), end: try at("23:30"))])
    }

    func testUpcomingShowsTheNextStopAndTheOneAfter() throws {
        let result = try moment(try kyotoDay(), "09:00")
        XCTAssertEqual(result.phase, .upcoming)
        XCTAssertEqual(result.plan?.id, EntityID(rawValue: 1))
        XCTAssertEqual(result.later?.id, EntityID(rawValue: 2))
        XCTAssertEqual(result.staleDate, try at("10:00"))
    }

    func testTransportInProgressIsOnBoardWithTimeProgress() throws {
        let result = try moment(try kyotoDay(), "12:00")
        XCTAssertEqual(result.phase, .onBoard)
        XCTAssertEqual(result.plan?.id, EntityID(rawValue: 2))
        XCTAssertEqual(result.later?.id, EntityID(rawValue: 3))
        XCTAssertEqual(result.progress, TripActivityProgress(startedAt: try at("11:30"), arrival: try at("13:45")))
        XCTAssertEqual(result.staleDate, try at("13:45"))
    }

    func testLocationEstimatesArrivalFromDistanceAndSpeed() throws {
        let result = try moment(try kyotoDay(), "13:00", TransitFacts(boarded: true, moving: true, remainingMeters: 12_000, speed: 40))
        XCTAssertEqual(result.progress?.arrival, try at("13:05"))
        XCTAssertEqual(result.progress?.remainingMeters, 12_000)
    }

    func testStillAtTheOriginTenMinutesAfterDepartureIsMissed() throws {
        let facts = TransitFacts(atOrigin: true)
        XCTAssertEqual(try moment(try kyotoDay(), "11:35", facts).phase, .onBoard)
        let missed = try moment(try kyotoDay(), "11:45", facts)
        XCTAssertEqual(missed.phase, .missedDeparture)
        XCTAssertNil(missed.progress)
    }

    func testFlightsIgnoreTheOriginFence() throws {
        let stops = [try stop(1, .flight, "11:30", "13:45"), try stop(2, .meal, "19:00")]
        XCTAssertEqual(try moment(stops, "12:00", TransitFacts(atOrigin: true)).phase, .onBoard)
    }

    func testFlightsIgnoreMovementAfterTheirEnd() throws {
        let stops = [try stop(1, .flight, "11:30", "13:45"), try stop(2, .meal, "19:00")]
        let result = try moment(stops, "14:00", TransitFacts(moving: true, remainingMeters: 50_000))
        XCTAssertEqual(result.phase, .upcoming)
        XCTAssertEqual(result.plan?.id, EntityID(rawValue: 2))
    }

    func testArrivingEarlyEndsTheRide() throws {
        let result = try moment(try kyotoDay(), "13:30", TransitFacts(arrived: [EntityID(rawValue: 2)]))
        XCTAssertEqual(result.phase, .upcoming)
        XCTAssertEqual(result.plan?.id, EntityID(rawValue: 3))
    }

    func testStillMovingFarFromTheDestinationExtendsTheRideForAtMostTwoHours() throws {
        let facts = TransitFacts(moving: true, remainingMeters: 30_000)
        let late = try moment(try kyotoDay(), "14:00", facts)
        XCTAssertEqual(late.phase, .onBoard)
        XCTAssertEqual(late.plan?.id, EntityID(rawValue: 2))
        let capped = try moment(try kyotoDay(), "15:50", facts)
        XCTAssertEqual(capped.phase, .upcoming)
        XCTAssertEqual(capped.plan?.id, EntityID(rawValue: 4))
    }

    func testTransportWithoutAnEndIsDepartedUntilTheNextStop() throws {
        let stops = [try stop(1, .bus, "11:30"), try stop(2, .meal, "14:30")]
        let result = try moment(stops, "12:00")
        XCTAssertEqual(result.phase, .departed)
        XCTAssertNil(result.progress)
        XCTAssertEqual(result.staleDate, try at("14:30"))
        XCTAssertEqual(try moment(stops, "14:00", TransitFacts(arrived: [EntityID(rawValue: 1)])).phase, .upcoming)
    }

    func testReachingAStopEarlySkipsToTheNextOne() throws {
        let result = try moment(try kyotoDay(), "16:30", TransitFacts(arrived: [EntityID(rawValue: 4)]))
        XCTAssertEqual(result.plan?.id, EntityID(rawValue: 5))
    }

    func testNonTransportStopsWithAnEndAreNeverOnBoard() throws {
        let stops = [try stop(1, .meal, "12:00", "13:30"), try stop(2, .sight, "15:00")]
        let result = try moment(stops, "12:30", TransitFacts(moving: true, remainingMeters: 9_000))
        XCTAssertEqual(result.phase, .upcoming)
        XCTAssertEqual(result.plan?.id, EntityID(rawValue: 2))
    }

    func testAfterTheLastStopTheDayIsDone() throws {
        let result = try moment(try kyotoDay(), "20:00")
        XCTAssertEqual(result.phase, .dayDone)
        XCTAssertNil(result.plan)
        XCTAssertNil(result.staleDate)
    }

    func testArrivalEstimatesStayWithinAnHourEarlyAndTheDelayCap() throws {
        let crawling = try moment(try kyotoDay(), "12:00", TransitFacts(boarded: true, moving: true, remainingMeters: 100_000, speed: 2))
        XCTAssertEqual(crawling.progress?.arrival, try at("15:45"))
        let racing = try moment(try kyotoDay(), "12:00", TransitFacts(boarded: true, moving: true, remainingMeters: 1_000, speed: 300))
        XCTAssertEqual(racing.progress?.arrival, try at("12:45"))
    }

    func testARideWithoutAnEndOrANextStopStopsAfterFourHours() throws {
        let stops = [try stop(1, .bus, "11:30")]
        XCTAssertEqual(try moment(stops, "15:00").phase, .departed)
        XCTAssertEqual(try moment(stops, "15:31").phase, .dayDone)
    }
}
