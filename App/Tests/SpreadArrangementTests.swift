import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class SpreadArrangementTests: XCTestCase {
    func testArrangementIsAvailableOnSupportedOS() {
        let primary = UIViewController()
        let secondary = UIViewController()
        if #available(iOS 27.1, *) {
            XCTAssertTrue(SpreadArrangement.isAvailable)
            XCTAssertNotNil(SpreadArrangement.make(primary: primary, secondary: secondary))
        } else {
            XCTAssertFalse(SpreadArrangement.isAvailable)
            XCTAssertNil(SpreadArrangement.make(primary: primary, secondary: secondary))
        }
    }
}
