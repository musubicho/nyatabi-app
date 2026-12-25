import XCTest
@testable import Nyatabi

final class JourneyLayerPresetTests: XCTestCase {

    func testOnlyAnExactMatchCountsAsAPreset() {
        XCTAssertEqual(JourneyLayers.Preset(matching: [.lodging, .places, .transport]), .itinerary)
        XCTAssertEqual(JourneyLayers.Preset(matching: .all), .all)
        XCTAssertNil(JourneyLayers.Preset(matching: [.spending, .maps]))
    }
}
