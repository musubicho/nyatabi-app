import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class FootprintStillnessTests: XCTestCase {
    private let homeCenter = GeoPoint(latitude: 31.2200, longitude: 121.4500)
    private let cafe = GeoPoint(latitude: 31.2300, longitude: 121.4700)
    private let nearCafe = GeoPoint(latitude: 31.2304, longitude: 121.4700)
    private let far = GeoPoint(latitude: 31.3000, longitude: 121.6000)
    private lazy var home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: homeCenter, radius: 150, origin: .pinned, state: .confirmed, createdAt: .distantPast)

    private func stillness() -> FootprintStillness {
        let stillness = FootprintStillness()
        stillness.update(active: true, context: MotionContext(everyday: true, pauseWhenStill: true, liveSharing: false, places: [home]), foreground: false)
        return stillness
    }

    private func sat(since minutes: Double) -> ActivitySample {
        ActivitySample(stationary: true, moving: false, startDate: Date().addingTimeInterval(-minutes * 60))
    }

    func testAVisitArrivalSurvivesTheNextRefresh() {
        let stillness = stillness()
        stillness.fix(far, accuracy: 30)
        stillness.handle(.visitArrived(cafe))
        stillness.update(active: true, context: MotionContext(everyday: true, pauseWhenStill: true, liveSharing: false, places: [home]), foreground: false)
        XCTAssertEqual(stillness.state, .still(cafe))
    }

    func testTheFirstFixAfterARelaunchPausesWhenAlreadyStill() {
        let stillness = stillness()
        stillness.observe(sat(since: 60))
        XCTAssertEqual(stillness.state, .moving)
        stillness.fix(cafe, accuracy: 30)
        XCTAssertEqual(stillness.state, .still(cafe))
    }

    func testStillnessComesBackAfterAFalseExit() {
        let stillness = stillness()
        stillness.fix(cafe, accuracy: 30)
        stillness.observe(sat(since: 60))
        stillness.fix(cafe, accuracy: 30)
        stillness.handle(.fenceExited)
        XCTAssertEqual(stillness.state, .moving)
        stillness.fix(nearCafe, accuracy: 30)
        XCTAssertEqual(stillness.state, .still(nearCafe))
    }

    func testMovingAgainForgetsTheStillTime() {
        let stillness = stillness()
        stillness.observe(sat(since: 60))
        stillness.observe(ActivitySample(stationary: false, moving: true, startDate: Date()))
        stillness.fix(cafe, accuracy: 30)
        XCTAssertEqual(stillness.state, .moving)
    }

    func testAPlaceFenceIsAssumedInsideOnceThere() {
        let stillness = stillness()
        stillness.fix(far, accuracy: 30)
        let key = "place:\(home.id)"
        XCTAssertEqual(stillness.wantedFences()[key]?.inside, false)
        stillness.handle(.visitArrived(homeCenter))
        XCTAssertEqual(stillness.state, .atPlace(home.id))
        XCTAssertEqual(stillness.wantedFences()[key]?.inside, true)
    }

    func testAHostedViewStaysInTheCellItMovedTo() {
        let first = HostedViewCell(frame: .zero), second = HostedViewCell(frame: .zero)
        let shared = UIView(), other = UIView()
        first.host(shared, .trailing)
        second.host(shared, .trailing)
        first.host(other, .trailing)
        XCTAssertTrue(shared.superview === second.contentView)
        XCTAssertTrue(other.superview === first.contentView)
    }
}
