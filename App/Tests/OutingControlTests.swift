import XCTest
@testable import Nyatabi

final class OutingControlTests: XCTestCase {
    func testTurningOnStartsForProWithAlwaysLocation() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: true, alwaysAuthorized: true), .start)
    }

    func testTurningOnWithoutProOpensThePaywall() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: false, alwaysAuthorized: true), .paywall)
    }

    func testTurningOnWithoutAlwaysLocationAsksInTheApp() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: true, alwaysAuthorized: false), .permission)
    }

    func testTurningOffAlwaysStops() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: false, pro: false, alwaysAuthorized: false), .stop)
    }

    func testTheControlReadsTheOutingFromTheAppGroup() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "outing-control-tests"))
        defer { defaults.removePersistentDomain(forName: "outing-control-tests") }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(OutingControlState.isOn(in: defaults, now: start))
        OutingControlState.write(startedAt: start, in: defaults)
        XCTAssertTrue(OutingControlState.isOn(in: defaults, now: start.addingTimeInterval(3_600)))
        XCTAssertFalse(OutingControlState.isOn(in: defaults, now: start.addingTimeInterval(4 * 3_600)))
        OutingControlState.write(startedAt: nil, in: defaults)
        XCTAssertFalse(OutingControlState.isOn(in: defaults, now: start))
    }
}
