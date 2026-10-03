import Foundation
import LedgerDomain
import Testing

private func minutes(_ value: Double) -> TimeInterval { value * 60 }

@Test func shortLegsAskOnlyForWalking() {
    #expect(TravelLeg.modesToRequest(distance: 500) == [.walk])
}

@Test func midLegsAskForEveryMode() {
    #expect(TravelLeg.modesToRequest(distance: 2_000) == [.walk, .transit, .car])
}

@Test func longLegsSkipWalking() {
    #expect(TravelLeg.modesToRequest(distance: 5_000) == [.transit, .car])
}

@Test func aShortWalkWinsOverAFasterCar() {
    #expect(TravelLeg.pick([.walk: minutes(15), .car: minutes(4)]) == .walk)
}

@Test func slowRuralTransitLosesToTheCar() {
    #expect(TravelLeg.pick([.transit: minutes(70), .car: minutes(20)]) == .car)
}

@Test func cityTransitWinsWhenCloseToTheCar() {
    #expect(TravelLeg.pick([.transit: minutes(15), .car: minutes(15)]) == .transit)
}

@Test func aLongWalkFallsThroughToTransit() {
    #expect(TravelLeg.pick([.walk: minutes(25), .transit: minutes(15), .car: minutes(10)]) == .transit)
}

@Test func theOnlyResultIsUsedWhenNoRuleMatches() {
    #expect(TravelLeg.pick([.walk: minutes(25)]) == .walk)
    #expect(TravelLeg.pick([.transit: minutes(30)]) == .transit)
}

@Test func noResultsPickNothing() {
    #expect(TravelLeg.pick([:]) == nil)
}
