import Foundation
import LedgerDomain
import Testing

@Test(arguments: FootprintPreset.allCases)
func aPresetRoundTripsThroughACorrection(_ preset: FootprintPreset) {
    let correction = FootprintCorrection(range: DateInterval(start: .distantPast, duration: 60), scene: preset.scene, role: preset.role)
    #expect(FootprintPreset(correction) == preset)
}

@Test func olderCombinationsHaveNoPreset() {
    #expect(FootprintPreset(FootprintCorrection(range: DateInterval(start: .distantPast, duration: 60), scene: .trip, role: .residence)) == nil)
}
