import XCTest
@testable import Nyatabi

@MainActor
final class ToastModelTests: XCTestCase {
    func testAToastFadingOutAfterClearKeepsItsOwnSize() {
        let model = ToastModel()
        var front = ToastModel.Item(message: "Saved", style: .success, merge: nil)
        front.size = CGSize(width: 200, height: 50)
        front.revealed = true
        var behind = ToastModel.Item(message: "Moved", style: .success, merge: nil)
        behind.size = CGSize(width: 180, height: 44)
        behind.revealed = true
        model.items = [front, behind]
        model.items.removeAll()
        XCTAssertEqual(model.size(of: behind, at: 1), CGSize(width: 180, height: 44))
        XCTAssertEqual(model.center(of: behind, at: 1).y, model.anchor.y + ToastModel.peek + 22)
    }
}
