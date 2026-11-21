import Foundation
import LedgerDomain
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func sample(_ kind: MotionKind, _ minute: Double) -> MotionSample {
    MotionSample(kind: kind, startDate: t0 + minute * 60)
}

@Test func threeMinutesOnFootTurnsFineOn() {
    let samples = [sample(.still, 0), sample(.foot, 10)]
    #expect(!FootprintAutoFine.decide(samples: samples, wasFine: false, now: t0 + 12 * 60))
    #expect(FootprintAutoFine.decide(samples: samples, wasFine: false, now: t0 + 13 * 60))
}

@Test func cyclingCountsAsMoving() {
    #expect(FootprintAutoFine.decide(samples: [sample(.foot, 0), sample(.cycle, 1)], wasFine: false, now: t0 + 3 * 60))
}

@Test func drivingDoesNotTurnFineOn() {
    #expect(!FootprintAutoFine.decide(samples: [sample(.vehicle, 0)], wasFine: false, now: t0 + 20 * 60))
}

@Test func fineStaysOnThroughShortStops() {
    let samples = [sample(.foot, 0), sample(.still, 10)]
    #expect(FootprintAutoFine.decide(samples: samples, wasFine: true, now: t0 + 14 * 60))
    #expect(!FootprintAutoFine.decide(samples: samples, wasFine: true, now: t0 + 15 * 60))
}

@Test func noSamplesKeepTheCurrentState() {
    #expect(FootprintAutoFine.decide(samples: [], wasFine: true, now: t0))
    #expect(!FootprintAutoFine.decide(samples: [], wasFine: false, now: t0))
}

@Test func autoFineNeedsEverydayFootprintAndNormalPower() {
    let on = FootprintSettings(everyday: .saver, autoFine: true)
    #expect(FootprintPlan.everyday(trips: [], settings: on, lowPower: false, moving: true) == .fine)
    #expect(FootprintPlan.everyday(trips: [], settings: on, lowPower: false, moving: false) == .saver)
    #expect(FootprintPlan.everyday(trips: [], settings: on, lowPower: true, moving: true) == .saver)
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(everyday: .saver), lowPower: false, moving: true) == .saver)
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(autoFine: true), lowPower: false, moving: true) == nil)
}

@Test func settingsSavedBeforeAutoFineStillDecode() throws {
    let old = #"{"tripDefault":"fine","trips":[],"today":[],"everyday":"saver","pauseWhenStill":false,"suggestPlaces":true,"privacyZones":[],"simplifyAfter":"never"}"#
    let settings = try JSONDecoder().decode(FootprintSettings.self, from: Data(old.utf8))
    #expect(settings.tripDefault == .fine)
    #expect(settings.everyday == .saver)
    #expect(!settings.pauseWhenStill)
    #expect(!settings.autoFine)
    #expect(!settings.readWorkouts)
}
