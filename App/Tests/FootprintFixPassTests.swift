import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class FootprintFixPassTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func point(_ minutes: Double, _ latitude: Double) -> TrackPoint {
        TrackPoint(at: start.addingTimeInterval(minutes * 60), latitude: latitude, longitude: 120.15, accuracy: 10, source: .fine)
    }

    func testTheDayCardRunsOnlyTheLatestNeighbourHandlers() throws {
        let card = FootprintDayCard(timeline: UIView())
        var calls: [String] = []
        card.show(.init(title: "a", detail: nil, next: .init(label: "x") { calls.append("first") }))
        card.show(.init(title: "b", detail: nil, next: .init(label: "y") { calls.append("second") }))
        let next = try XCTUnwrap(card.button(identified: "footprint-segment-next"))
        next.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(calls, ["second"])
    }

    func testTheCardCellRunsOnlyTheLatestAction() {
        let cell = LifetimeCardCell(frame: .zero)
        var calls = 0
        cell.showAction("Stop") { calls += 1 }
        cell.showAction("Stop") { calls += 10 }
        cell.action.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(calls, 10)
    }

    func testTodaysSpanGrowingIsNotANewSpan() {
        let old = DateInterval(start: start, duration: 3_600)
        XCTAssertFalse(DayTimelineLayout.isNewSpan(old: old, new: DateInterval(start: start, duration: 3_660)))
        XCTAssertTrue(DayTimelineLayout.isNewSpan(old: old, new: DateInterval(start: start.addingTimeInterval(86_400), duration: 3_600)))
    }

    func testTodaysCameraCoversTheLastTwoHours() {
        let points = [point(0, 30.20), point(60, 30.22), point(200, 30.24), point(230, 30.25)]
        XCTAssertEqual(DayCamera.recent(points, now: start.addingTimeInterval(240 * 60)).map(\.latitude), [30.24, 30.25])
        XCTAssertEqual(DayCamera.recent(points, now: start.addingTimeInterval(600 * 60)).map(\.latitude), [30.25])
        XCTAssertTrue(DayCamera.recent([], now: start).isEmpty)
    }

    func testReplayDistanceGrowsWithTheHead() {
        let points = [point(0, 30.25), point(10, 30.26), point(20, 30.27)]
        XCTAssertEqual(DayReplay.distance(points, upTo: 0), 0, accuracy: 0.1)
        XCTAssertEqual(DayReplay.distance(points, upTo: 1.5), 1_668, accuracy: 5)
        XCTAssertEqual(DayReplay.distance(points, upTo: 2), 2_224, accuracy: 5)
    }

    func testARecentWorkoutWithoutAStoredRouteIsRetried() {
        let now = start
        XCTAssertTrue(WorkoutRouteImporter.needsRoute(id: "a", end: now.addingTimeInterval(-3_600), stored: [], now: now))
        XCTAssertFalse(WorkoutRouteImporter.needsRoute(id: "a", end: now.addingTimeInterval(-3_600), stored: ["a"], now: now))
        XCTAssertFalse(WorkoutRouteImporter.needsRoute(id: "b", end: now.addingTimeInterval(-3 * 86_400), stored: [], now: now))
    }

    func testTheTripActivityRefreshesWhenAnOutingStartsOrEndsOnATrip() {
        XCTAssertTrue(OutingActivityController.refreshesTrip(had: true, has: false, inTrip: true))
        XCTAssertTrue(OutingActivityController.refreshesTrip(had: false, has: true, inTrip: true))
        XCTAssertFalse(OutingActivityController.refreshesTrip(had: true, has: true, inTrip: true))
        XCTAssertFalse(OutingActivityController.refreshesTrip(had: true, has: false, inTrip: false))
    }
}

extension FootprintDayCard {
    func button(identified identifier: String) -> UIButton? {
        var stack: [UIView] = [self]
        while let view = stack.popLast() {
            if let button = view as? UIButton, button.accessibilityIdentifier == identifier { return button }
            stack.append(contentsOf: view.subviews)
        }
        return nil
    }
}
