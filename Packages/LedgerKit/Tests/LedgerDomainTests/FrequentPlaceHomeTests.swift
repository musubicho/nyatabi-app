import Foundation
import LedgerDomain
import Testing

private func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day * 86_400)) }

private func home(_ periods: [DateInterval] = [], state: FrequentPlace.State = .confirmed) -> FrequentPlace {
    FrequentPlace(id: EntityID(), kind: .home, name: nil, center: GeoPoint(latitude: 31, longitude: 121), radius: 150, origin: .learned,
                  state: state, createdAt: date(50), periods: periods)
}

@Test func aConfirmedHomeWithoutDatesStartsWhenYouSettledThere() {
    #expect(home().dated(settledAt: date(10)).periods == [DateInterval(start: date(10), end: .distantFuture)])
    #expect(home().dated(settledAt: nil).periods == [DateInterval(start: date(50), end: .distantFuture)])
}

@Test func datingLeavesSuggestionsAndDatedHomesAlone() {
    #expect(home(state: .suggested).dated(settledAt: date(10)).periods.isEmpty)
    let dated = home([DateInterval(start: date(1), end: date(2))])
    #expect(dated.dated(settledAt: date(10)).periods == dated.periods)
}

@Test func movingInEndsTheHomeYouLeft() {
    let previous = home([DateInterval(start: date(10), end: .distantFuture)])
    let moved = FrequentPlace.endingOpenHomes([previous], at: date(100))
    #expect(moved.map(\.periods) == [[DateInterval(start: date(10), end: date(100))]])
}

@Test func movingInBeforeAHomeStartedLeavesItAlone() {
    let later = home([DateInterval(start: date(200), end: .distantFuture)])
    #expect(FrequentPlace.endingOpenHomes([later], at: date(100)).isEmpty)
}
