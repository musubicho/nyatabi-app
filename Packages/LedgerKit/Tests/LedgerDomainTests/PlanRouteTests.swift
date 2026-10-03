import Foundation
import LedgerDomain
import Testing

private func items(_ json: String) throws -> [PlanProposal.Item] {
    try PlanProposal.decode(#"{"plans":\#(json)}"#).plans
}

@Test func stopsRunByDateThenTimeWithIdeasLast() throws {
    let plans = try items("""
        [{"kind":"sight","title":"今帰仁城跡","startDate":"2026-10-12","startTime":"14:00"},
         {"kind":"sight","title":"美ら海水族館","startDate":"2026-10-12","startTime":"09:00"},
         {"kind":"sight","title":"古宇利島"},
         {"kind":"meal","title":"きしもと食堂","startDate":"2026-10-12"}]
        """)
    #expect(PlanRoute.order(plans, resolved: [0, 1, 2, 3]) == [1, 0, 3, 2])
}

@Test func unresolvedStopsAreLeftOff() throws {
    let plans = try items("""
        [{"kind":"sight","title":"A","startDate":"2026-10-12","startTime":"09:00"},
         {"kind":"sight","title":"B","startDate":"2026-10-12","startTime":"10:00"},
         {"kind":"sight","title":"C","startDate":"2026-10-12","startTime":"11:00"}]
        """)
    #expect(PlanRoute.order(plans, resolved: [0, 2]) == [0, 2])
}

@Test func legsJoinNeighboursOnTheSameDayOnly() throws {
    let plans = try items("""
        [{"kind":"sight","title":"A","startDate":"2026-10-12","startTime":"09:00"},
         {"kind":"sight","title":"B","startDate":"2026-10-12","startTime":"13:00"},
         {"kind":"sight","title":"C","startDate":"2026-10-13","startTime":"09:00"},
         {"kind":"sight","title":"D"},
         {"kind":"sight","title":"E"}]
        """)
    #expect(PlanRoute.legsBetween(plans, order: [0, 1, 2, 3, 4]) == [PlanRoute.Leg(from: 0, to: 1)])
}

@Test func aChosenModeWithoutATimeFallsBackToThePick() {
    var leg = PlanRoute.Leg(from: 0, to: 1, times: [.car: 600])
    leg.chosen = .walk
    #expect(leg.mode == .car)
    leg.chosen = .car
    #expect(leg.mode == .car)
}

@Test func stopsThatFailedToResolveAreSearchedAgain() throws {
    let plans = try items("""
        [{"kind":"sight","title":"A","place":{"name":"A"}},
         {"kind":"sight","title":"B","place":{"name":"B"}},
         {"kind":"sight","title":"C","place":{"name":"C"}},
         {"kind":"sight","title":"D"}]
        """)
    let a = Candidate(name: "A", latitude: 26.69, longitude: 127.87)
    var route = PlanRoute(stops: [.init(item: 0, place: a), .init(item: 1, place: nil)])
    #expect(route.pendingItems(plans) == [1, 2])
    route.resolve([.init(item: 1, place: a), .init(item: 2, place: nil)])
    #expect(route.stops.compactMap { $0.place == nil ? nil : $0.item } == [0, 1])
    #expect(route.pendingItems(plans) == [2])
}
