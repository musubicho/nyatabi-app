import XCTest
@testable import Nyatabi

final class PhotoPanelSelectionTests: XCTestCase {
    func testPicksAreNumberedInTapOrder() {
        var selection = PhotoPanelSelection(limit: 4)
        selection.toggle("b")
        selection.toggle("a")
        XCTAssertEqual(selection.order(of: "b"), 1)
        XCTAssertEqual(selection.order(of: "a"), 2)
        XCTAssertNil(selection.order(of: "c"))
        XCTAssertEqual(selection.ids, ["b", "a"])
    }

    func testUnpickingRenumbersTheRest() {
        var selection = PhotoPanelSelection(limit: 4)
        for id in ["a", "b", "c"] { selection.toggle(id) }
        selection.toggle("a")
        XCTAssertEqual(selection.order(of: "b"), 1)
        XCTAssertEqual(selection.order(of: "c"), 2)
        XCTAssertEqual(selection.remaining, 2)
    }

    func testFullSelectionRefusesNewPicksButStillUnpicks() {
        var selection = PhotoPanelSelection(limit: 2)
        XCTAssertTrue(selection.toggle("a"))
        XCTAssertTrue(selection.toggle("b"))
        XCTAssertTrue(selection.isFull)
        XCTAssertFalse(selection.toggle("c"))
        XCTAssertEqual(selection.ids, ["a", "b"])
        XCTAssertTrue(selection.toggle("a"))
        XCTAssertTrue(selection.toggle("c"))
        XCTAssertEqual(selection.ids, ["b", "c"])
    }

    func testNoRoomLeftMeansNothingCanBePicked() {
        var selection = PhotoPanelSelection(limit: -1)
        XCTAssertTrue(selection.isFull)
        XCTAssertFalse(selection.toggle("a"))
    }

    func testRetainDropsPhotosThatAreGone() {
        var selection = PhotoPanelSelection(limit: 4)
        for id in ["a", "b", "c"] { selection.toggle(id) }
        selection.retain(["c", "a"])
        XCTAssertEqual(selection.ids, ["a", "c"])
    }
}
