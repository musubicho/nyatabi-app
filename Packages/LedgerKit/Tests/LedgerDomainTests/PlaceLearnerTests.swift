import Foundation
import LedgerDomain
import Testing

private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
private let flat = GeoPoint(latitude: 31.2200, longitude: 121.4500)
private let office = GeoPoint(latitude: 31.2400, longitude: 121.5000)
private let friend = GeoPoint(latitude: 31.2000, longitude: 121.4000)

private func at(_ day: Int, _ hour: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = shanghai
    return calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
}

private func night(_ day: Int, at point: GeoPoint = flat) -> Stay {
    Stay(arrivedAt: at(day, 21), departedAt: at(day + 1, 8), center: point, accuracy: 30)
}

private func workday(_ day: Int, hours: Int = 8) -> Stay {
    Stay(arrivedAt: at(day, 9), departedAt: at(day, 9 + hours), center: office, accuracy: 30)
}

private func learn(_ stays: [Stay], places: [FrequentPlace] = [], trips: [DateInterval] = [], now: Date = at(14, 12)) -> [FrequentPlace] {
    PlaceLearner.suggest(stays: stays, places: places, tripIntervals: trips, timeZone: shanghai, now: now)
}

private func place(_ center: GeoPoint, _ kind: FrequentPlace.Kind = .other, state: FrequentPlace.State) -> FrequentPlace {
    FrequentPlace(id: EntityID(), kind: kind, name: nil, center: center, radius: 150, origin: .learned, state: state, createdAt: .distantPast)
}

@Test func threeNightsInOnePlaceSuggestHome() {
    let found = learn([night(5), night(7), night(9)])
    #expect(found.count == 1)
    #expect(found.first?.kind == .home)
    #expect(found.first?.state == .suggested)
    #expect(found.first?.origin == .learned)
    #expect((found.first?.center.meters(to: flat) ?? .infinity) < 1)
}

@Test func twoNightsAreNotEnough() {
    #expect(learn([night(5), night(7)]).isEmpty)
}

@Test func fiveWorkdaysSuggestWork() {
    let found = learn([5, 6, 7, 8, 9].map { workday($0) })
    #expect(found.map(\.kind) == [.work])
}

@Test func shortVisitsDoNotCount() {
    #expect(learn([5, 6, 7, 8, 9].map { workday($0, hours: 1) }).isEmpty)
}

@Test func staysDuringATripAreIgnored() {
    let trip = DateInterval(start: at(4, 0), end: at(11, 0))
    #expect(learn([night(5), night(7), night(9)], trips: [trip]).isEmpty)
}

@Test func onlyTheLastTwoWeeksCount() {
    #expect(learn([night(5), night(7), night(9)], now: at(25, 12)).isEmpty)
}

@Test func knownAndDismissedPlacesAreNotSuggestedAgain() {
    let nights = [night(5), night(7), night(9)]
    #expect(learn(nights, places: [place(flat, .home, state: .confirmed)]).isEmpty)
    #expect(learn(nights, places: [place(flat, state: .dismissed)]).isEmpty)
}

@Test func theRadiusStaysBetweenOneAndTwoAndAHalfHundredMeters() {
    let tight = learn([night(5), night(7), night(9)])
    #expect(tight.first?.radius == 100)
    let spread = learn([night(5), night(7, at: GeoPoint(latitude: 31.2212, longitude: 121.4500)), night(9)]).first?.radius ?? 0
    #expect(spread > 100 && spread <= 250)
}

@Test func atMostThreeSuggestionsWaitAtOnce() {
    let pending = [place(GeoPoint(latitude: 30, longitude: 120), state: .suggested), place(GeoPoint(latitude: 30.1, longitude: 120), state: .suggested)]
    let stays = [night(1), night(3), night(5)] + [5, 6, 7, 8, 9].map { workday($0) } + [night(2, at: friend), night(4, at: friend), night(6, at: friend)]
    #expect(learn(stays, places: pending).count == 1)
    #expect(learn(stays).count == 3)
}

@Test func aSecondPlaceToSleepIsNotAnotherHome() {
    let stays = [night(1), night(3), night(5), night(7), night(2, at: friend), night(4, at: friend), night(6, at: friend)]
    #expect(learn(stays).map(\.kind) == [.home, .other])
}

@Test func aHomeYouMovedOutOfDoesNotBlockTheNewOne() {
    var previous = place(friend, .home, state: .confirmed)
    previous.periods = [DateInterval(start: at(1, 0) - 400 * 86_400, end: at(1, 0))]
    let stays = (5...9).map { night($0) }
    #expect(learn(stays, places: [previous]).first?.kind == .home)
}
