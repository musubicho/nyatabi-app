import Foundation
import LedgerDomain
import Testing

private let homeCenter = GeoPoint(latitude: 31.2200, longitude: 121.4500)
private let home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: homeCenter, radius: 150, origin: .learned, state: .confirmed, createdAt: .distantPast)
private let maybe = FrequentPlace(id: EntityID(), kind: .other, name: nil, center: GeoPoint(latitude: 31.2400, longitude: 121.4800), radius: 150,
                                  origin: .learned, state: .suggested, createdAt: .distantPast)
private let cafe = GeoPoint(latitude: 31.2300, longitude: 121.4700)
private let nearCafe = GeoPoint(latitude: 31.2304, longitude: 121.4700)
private let farFromCafe = GeoPoint(latitude: 31.2330, longitude: 121.4700)

private func context(everyday: Bool = true, pause: Bool = true, live: Bool = false, places: [FrequentPlace] = [home, maybe]) -> MotionContext {
    MotionContext(everyday: everyday, pauseWhenStill: pause, liveSharing: live, places: places)
}

@Test func tenStillMinutesPauseAtTheLastFix() {
    #expect(FootprintMotion.next(.moving, .stationary(for: 9 * 60, at: cafe), context()) == .moving)
    #expect(FootprintMotion.next(.moving, .stationary(for: 10 * 60, at: cafe), context()) == .still(cafe))
}

@Test func aVisitArrivalOrASystemPausePausesRightAway() {
    #expect(FootprintMotion.next(.moving, .visitArrived(cafe), context()) == .still(cafe))
    #expect(FootprintMotion.next(.moving, .paused(cafe), context()) == .still(cafe))
}

@Test func leavingTheStillAnchorResumes() {
    for event: MotionEvent in [.fenceExited, .visitDeparted, .movingDetected, .fix(farFromCafe, accuracy: 10)] {
        #expect(FootprintMotion.next(.still(cafe), event, context()) == .moving)
    }
    #expect(FootprintMotion.next(.still(cafe), .fix(nearCafe, accuracy: 10), context()) == .still(cafe))
}

@Test func reachingAConfirmedPlaceStopsRecordingThere() {
    #expect(FootprintMotion.next(.moving, .visitArrived(homeCenter), context()) == .atPlace(home.id))
    #expect(FootprintMotion.next(.moving, .fix(homeCenter, accuracy: 10), context()) == .atPlace(home.id))
    #expect(FootprintMotion.next(.still(cafe), .fix(homeCenter, accuracy: 10), context()) == .atPlace(home.id))
}

@Test func suggestedPlacesDoNotStopRecording() {
    #expect(FootprintMotion.next(.moving, .fix(maybe.center, accuracy: 10), context()) == .moving)
    #expect(FootprintMotion.next(.moving, .visitArrived(maybe.center), context()) == .still(maybe.center))
}

@Test func walkingAroundInsideAPlaceKeepsItPaused() {
    #expect(FootprintMotion.next(.atPlace(home.id), .movingDetected, context()) == .atPlace(home.id))
    #expect(FootprintMotion.next(.atPlace(home.id), .stationary(for: 3_600, at: homeCenter), context()) == .atPlace(home.id))
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(GeoPoint(latitude: 31.2205, longitude: 121.4500), accuracy: 10), context()) == .atPlace(home.id))
}

@Test func leavingAPlaceResumes() {
    #expect(FootprintMotion.next(.atPlace(home.id), .fenceExited, context()) == .moving)
    #expect(FootprintMotion.next(.atPlace(home.id), .visitDeparted, context()) == .moving)
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(cafe, accuracy: 10), context()) == .moving)
}

@Test func tripsIgnoreFrequentPlaces() {
    #expect(FootprintMotion.next(.moving, .visitArrived(homeCenter), context(everyday: false)) == .still(homeCenter))
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(homeCenter, accuracy: 10), context(everyday: false)) == .moving)
}

@Test func aDeletedPlaceNoLongerHoldsThePause() {
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(homeCenter, accuracy: 10), context(places: [])) == .moving)
}

@Test func liveSharingNeverPauses() {
    #expect(FootprintMotion.next(.moving, .visitArrived(cafe), context(live: true)) == .moving)
    #expect(FootprintMotion.next(.still(cafe), .fix(nearCafe, accuracy: 10), context(live: true)) == .moving)
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(homeCenter, accuracy: 10), context(live: true)) == .moving)
}

@Test func turningPausingOffStillLetsPlacesStopRecording() {
    #expect(FootprintMotion.next(.moving, .stationary(for: 3_600, at: cafe), context(pause: false)) == .moving)
    #expect(FootprintMotion.next(.moving, .visitArrived(cafe), context(pause: false)) == .moving)
    #expect(FootprintMotion.next(.still(cafe), .fix(nearCafe, accuracy: 10), context(pause: false)) == .moving)
    #expect(FootprintMotion.next(.moving, .visitArrived(homeCenter), context(pause: false)) == .atPlace(home.id))
}

@Test func distancesBetweenPointsAreGreatCircleMeters() {
    #expect(abs(cafe.meters(to: farFromCafe) - 333.6) < 1)
    #expect(home.contains(GeoPoint(latitude: 31.2213, longitude: 121.4500)))
    #expect(!home.contains(GeoPoint(latitude: 31.2214, longitude: 121.4500)))
}

@Test func aVagueFixDoesNotEndAStayOrAPlace() {
    let blurry = GeoPoint(latitude: 31.2350, longitude: 121.4700)
    #expect(FootprintMotion.next(.still(cafe), .fix(blurry, accuracy: 800), context()) == .still(cafe))
    #expect(FootprintMotion.next(.still(cafe), .fix(blurry, accuracy: 20), context()) == .moving)
    let outsideHome = GeoPoint(latitude: 31.2240, longitude: 121.4500)
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(outsideHome, accuracy: 600), context()) == .atPlace(home.id))
    #expect(FootprintMotion.next(.atPlace(home.id), .fix(outsideHome, accuracy: 20), context()) == .moving)
}
