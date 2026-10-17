import Foundation
import LedgerDomain
import Testing

@Test(arguments: FootprintPreset.allCases)
func aPresetRoundTripsThroughACorrection(_ preset: FootprintPreset) {
    let correction = FootprintCorrection(range: DateInterval(start: .distantPast, duration: 60), scene: preset.scene, role: preset.role)
    #expect(FootprintPreset(correction) == preset)
}

@Test func presetsNeverPairATripWithAHome() {
    #expect(FootprintPreset.allCases.allSatisfy { !($0.scene == .trip && $0.role == .residence) })
    #expect(FootprintPreset.home.scene == .everyday && FootprintPreset.home.role == .residence)
    #expect(FootprintPreset.trip.scene == .trip)
    #expect(FootprintPreset.passingThrough.role == .transit && FootprintPreset.passingThrough.scene == nil)
}

@Test func olderCombinationsHaveNoPreset() {
    #expect(FootprintPreset(FootprintCorrection(range: DateInterval(start: .distantPast, duration: 60), scene: .trip, role: .residence)) == nil)
}
