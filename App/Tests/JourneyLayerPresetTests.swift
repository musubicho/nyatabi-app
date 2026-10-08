import XCTest
@testable import Nyatabi

final class JourneyLayerPresetTests: XCTestCase {
    func testPresetsCoverSpendingItineraryAndMap() {
        XCTAssertEqual(JourneyLayers.Preset.all.layers, .all)
        XCTAssertEqual(JourneyLayers.Preset.spending.layers, [.spending])
        XCTAssertEqual(JourneyLayers.Preset.itinerary.layers, [.transport, .places, .lodging])
        XCTAssertEqual(JourneyLayers.Preset.map.layers, [.maps, .places, .transport])
    }

    func testOnlyAnExactMatchCountsAsAPreset() {
        XCTAssertEqual(JourneyLayers.Preset(matching: [.lodging, .places, .transport]), .itinerary)
        XCTAssertEqual(JourneyLayers.Preset(matching: .all), .all)
        XCTAssertNil(JourneyLayers.Preset(matching: [.spending, .maps]))
    }
}
