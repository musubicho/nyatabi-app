import XCTest
@testable import Nyatabi

final class LifetimeReloadGateTests: XCTestCase {
    func testTheFirstLoadAndARangeChangeRefitTheMap() {
        var gate = LifetimeReloadGate()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(gate.decide(revision: 1, range: 0, now: start), .load(refit: true))
        XCTAssertEqual(gate.decide(revision: 1, range: 2, now: start.addingTimeInterval(1)), .load(refit: true))
    }

    func testNewPointsReloadAtMostEveryThirtySecondsWithoutMovingTheMap() {
        var gate = LifetimeReloadGate()
        let start = Date(timeIntervalSince1970: 1_000)
        _ = gate.decide(revision: 1, range: 0, now: start)
        XCTAssertEqual(gate.decide(revision: 1, range: 0, now: start.addingTimeInterval(5)), .none)
        XCTAssertEqual(gate.decide(revision: 2, range: 0, now: start.addingTimeInterval(10)), .wait(20))
        XCTAssertEqual(gate.decide(revision: 3, range: 0, now: start.addingTimeInterval(31)), .load(refit: false))
    }
}
