import LedgerDomain
import XCTest
@testable import Nyatabi

@MainActor
final class RelocationMatchTests: XCTestCase {
    private let shop = Candidate(name: "Xiaobaide Dongfang Kaoruzhu (Waimao Road Shop)", latitude: 18.29, longitude: 109.5, providerId: "H2710I3F9843B710818")
    private let pin = Candidate(name: "小白的东方烤乳猪", address: "三亚市天涯区外贸路8号", latitude: 18.29, longitude: 109.5)

    func testOneShopIsTheMatchAndSeveralAreNone() {
        XCTAssertEqual(AcceptedPlaces.relocationMatch([shop], hint: PlaceHint(name: "小白的东方烤乳猪")), shop)
        XCTAssertNil(AcceptedPlaces.relocationMatch([shop, pin], hint: PlaceHint(name: "小白的东方烤乳猪", address: "三亚市天涯区外贸路8号")))
    }

    // The search found no shop at the address and fell back to a pin there; with no address the lone guess is not trusted.
    func testTheAddressPinIsTakenOnlyWhenTheChangeGaveAnAddress() {
        XCTAssertEqual(AcceptedPlaces.relocationMatch([pin], hint: PlaceHint(name: "小白的东方烤乳猪", address: "三亚市天涯区外贸路8号")), pin)
        XCTAssertNil(AcceptedPlaces.relocationMatch([pin], hint: PlaceHint(name: "小白的东方烤乳猪")))
    }
}
