import XCTest
@testable import Nyatabi

final class OutingControlTests: XCTestCase {
    func testTurningOnStartsWhenLocationCanRecordInTheBackground() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: true, access: .recordable), .start)
    }

    func testTurningOnWithoutProOpensThePaywall() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: false, access: .recordable), .paywall)
    }

    func testTurningOnBeforeLocationWasAskedAsksInTheApp() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: true, access: .undetermined), .permission)
    }

    func testTurningOnWithLocationDeniedSendsToSettingsWithoutStarting() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: true, pro: true, access: .blocked), .settings)
    }

    func testTurningOffAlwaysStops() {
        XCTAssertEqual(OutingIntentRoute.decide(turnOn: false, pro: false, access: .blocked), .stop)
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
