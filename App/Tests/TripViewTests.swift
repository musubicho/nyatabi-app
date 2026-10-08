import LedgerDomain
import XCTest
@testable import Nyatabi

final class TripViewTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "TripViewTests")
        defaults.removePersistentDomain(forName: "TripViewTests")
    }

    func testTravelWhenNothingIsChosen() {
        let id = EntityID(rawValue: 1)
        XCTAssertEqual(TripView.resolve(ledgerId: id, stage: .upcoming(daysLeft: 3), defaults: defaults), .travel)
        XCTAssertEqual(TripView.resolve(ledgerId: id, stage: .inProgress(day: 2, count: 5), defaults: defaults), .travel)
    }

    func testFinishedTripsAlwaysShowOverview() {
        let id = EntityID(rawValue: 1)
        defaults.set(TripView.ledger.rawValue, forKey: TripView.defaultKey)
        TripView.remember(.travel, ledgerId: id, defaults: defaults)
        XCTAssertFalse(TripView.isSwitchable(.finished))
        XCTAssertEqual(TripView.resolve(ledgerId: id, stage: .finished, defaults: defaults), .overview)
    }

    func testStartedTripsWithoutPlansOpenAsLedgerUnlessChosen() {
        let id = EntityID(rawValue: 1)
        XCTAssertEqual(TripView.resolve(ledgerId: id, stage: .inProgress(day: 1, count: 3), hasPlans: false, defaults: defaults), .ledger)
        XCTAssertEqual(TripView.resolve(ledgerId: id, stage: .upcoming(daysLeft: 5), hasPlans: false, defaults: defaults), .travel)
        TripView.remember(.travel, ledgerId: id, defaults: defaults)
        XCTAssertEqual(TripView.resolve(ledgerId: id, stage: .inProgress(day: 1, count: 3), hasPlans: false, defaults: defaults), .travel)
    }

    func testGlobalDefaultBeatsTravel() {
        defaults.set(TripView.ledger.rawValue, forKey: TripView.defaultKey)
        XCTAssertEqual(TripView.resolve(ledgerId: EntityID(rawValue: 1), stage: .upcoming(daysLeft: 1), defaults: defaults), .ledger)
    }

    func testChoiceIsRememberedPerLedger() {
        let chosen = EntityID(rawValue: 1)
        let other = EntityID(rawValue: 2)
        defaults.set(TripView.overview.rawValue, forKey: TripView.defaultKey)
        TripView.remember(.ledger, ledgerId: chosen, defaults: defaults)
        XCTAssertEqual(TripView.resolve(ledgerId: chosen, stage: .inProgress(day: 1, count: 3), defaults: defaults), .ledger)
        XCTAssertEqual(TripView.resolve(ledgerId: chosen, stage: .upcoming(daysLeft: 2), defaults: defaults), .ledger)
        XCTAssertEqual(TripView.resolve(ledgerId: other, stage: .inProgress(day: 1, count: 3), defaults: defaults), .overview)
        TripView.forgetAll(defaults: defaults)
        XCTAssertEqual(TripView.resolve(ledgerId: chosen, stage: .inProgress(day: 1, count: 3), defaults: defaults), .overview)
    }
}
