import LedgerDomain
import XCTest
@testable import Nyatabi

final class AttachedPlaceRowTests: XCTestCase {
    private let hint = PlaceHint(name: "Ichiran")
    private let attached = Candidate(name: "Ichiran", address: "道頓堀 1", latitude: 34.668, longitude: 135.501, providerId: "apple-1", provider: "apple")
    private let other = Candidate(name: "Ichiran Namba", latitude: 34.665, longitude: 135.502, providerId: "apple-2", provider: "apple")

    func testTheAttachedPlaceIsPickedAmongSeveralResults() {
        let list = PlaceMatching.leading(attached, in: [other])
        guard case .auto(let candidates, let selected) = ProposalPlaceRow(hint: hint, candidates: list, choice: nil, attached: attached) else {
            return XCTFail("an attached place is picked, not left for the user to choose")
        }
        XCTAssertEqual(candidates, [attached, other])
        XCTAssertEqual(selected, attached)
        XCTAssertEqual(ProposalPlaceRow.chosen(hint: hint, candidates: list, choice: nil, attached: attached), attached)
    }

    func testChangingThePlaceStillWins() {
        let list = PlaceMatching.leading(attached, in: [other])
        XCTAssertEqual(ProposalPlaceRow.chosen(hint: hint, candidates: list, choice: .candidate(other), attached: attached), other)
        XCTAssertNil(ProposalPlaceRow.chosen(hint: hint, candidates: list, choice: .declined, attached: attached))
    }

    func testWithoutAnAttachedPlaceSeveralResultsStillAsk() {
        guard case .multiple = ProposalPlaceRow(hint: hint, candidates: [attached, other], choice: nil) else { return XCTFail("several results ask the user") }
        XCTAssertNil(ProposalPlaceRow.chosen(hint: hint, candidates: [attached, other], choice: nil))
    }
}
