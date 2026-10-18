import UIKit
import XCTest
@testable import Nyatabi

final class ToastPlacementTests: XCTestCase {
    private let spread = CGRect(x: 0, y: 0, width: 867, height: 669)
    private let fold = CGRect(x: 455.5, y: 0, width: 40, height: 669)

    func testATouchOnTheLeftPagePutsTheToastOnTheLeftPage() {
        XCTAssertEqual(ToastPlacement.page(content: spread, fold: fold, touchX: 120), CGRect(x: 0, y: 0, width: 455.5, height: 669))
    }

    func testATouchOnTheRightPagePutsTheToastOnTheRightPage() {
        XCTAssertEqual(ToastPlacement.page(content: spread, fold: fold, touchX: 700), CGRect(x: 495.5, y: 0, width: 371.5, height: 669))
    }

    func testWithoutATouchTheToastGoesToTheRightPage() {
        XCTAssertEqual(ToastPlacement.page(content: spread, fold: fold, touchX: nil).minX, 495.5)
    }

    func testWithoutAVerticalFoldTheToastCentresInTheContent() {
        let content = CGRect(x: 0, y: 0, width: 382, height: 678)
        XCTAssertEqual(ToastPlacement.page(content: content, fold: nil, touchX: 50), content)
        let horizontal = CGRect(x: 0, y: 455, width: 669, height: 40)
        XCTAssertEqual(ToastPlacement.page(content: content, fold: horizontal, touchX: 50), content)
    }
}
