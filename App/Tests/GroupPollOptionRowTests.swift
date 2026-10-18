import XCTest
@testable import Nyatabi

@MainActor
final class GroupPollOptionRowTests: XCTestCase {
    func testATouchOnTheRowRunsItsAction() {
        let row = GroupPollOptionRow()
        var taps = 0
        row.show(GroupPollPresentation.Option(id: "o1", title: "Ramen", voters: [], share: 0, mine: false, winner: false, pickable: false, removable: false),
                 checkable: true, onTap: { taps += 1 })
        row.sendActions(for: .touchUpInside)
        XCTAssertEqual(taps, 1)
    }
}
