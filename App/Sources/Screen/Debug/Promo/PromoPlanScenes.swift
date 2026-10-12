#if DEBUG
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension PromoScene {
    static let ep1Plan = PromoScene(id: "ep1-plan", stage: .upcoming, beat: 7, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director, places: PromoKyotoPlan.places)
        guard let composer = director.require((director.top as? LedgerViewController)?.bottomBar, "the trip screen is not on top"),
              await chat.send("3 days in Kyoto, 3 of us, ramen & temples", from: composer) != nil else { return }
        let payload = PromoKyotoPlan.payload(stage: .upcoming)
        guard let id = await chat.card("propose_plans", payload: payload, lead: 0.2, chunk: 60, tick: 0.03,
                                       hold: (PromoKyotoPlan.firstDayEnd(in: payload), 1.2)) else { return }
        guard await chat.until(seconds: 3, { chat.routeResolved(id, stops: PromoKyotoPlan.stops.count) }) else {
            return director.fail("the route map did not place every stop")
        }
        guard await chat.shown("Add \(PromoKyotoPlan.stops.count)") else { return }
        await director.wait(0.35)
        guard await chat.press("Add \(PromoKyotoPlan.stops.count)", "accept") else { return }
        director.mark("accepted")
        guard await chat.accepted(id) else { return }
        director.mark("receipt")
    } setup: { store, cast in
        let titles = Set(PromoKyotoPlan.stops.map(\.title))
        let plans = try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: cast.trip.id) }
        for plan in plans where titles.contains(plan.title) { try store.deletePlan(id: plan.id) }
    }

    static let ep1Adjust = PromoScene(id: "ep1-adjust", stage: .upcoming, beat: 6, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director)
        guard let ledger = director.require(director.top as? LedgerViewController, "the trip screen is not on top"),
              let day = director.require(PromoSeed.tripDay(1, stage: .upcoming), "no date for Day 2"),
              await chat.send("Move Fushimi Inari to the morning", from: ledger.bottomBar) != nil,
              let id = await chat.card("propose_plan_changes", payload: PromoKyotoPlan.morningSwap(day: day), lead: 0.2, chunk: 30),
              await chat.shown("Apply 4") else { return }
        await director.wait(0.3)
        ledger.journeyTarget = day
        ledger.didPositionJourney = false
        guard await chat.press("Apply 4", "accept") else { return }
        director.mark("accepted")
        guard await chat.accepted(id) else { return }
        director.mark("receipt")
        await director.wait(0.45)
        chat.back()
    }
}

enum PromoKyotoPlan {
    struct Stop {
        var day: Int
        var time: String
        var kind: PlanKind
        var title: String
        var area: String
        var place: Candidate
    }

    static let stops: [Stop] = [
        Stop(day: 1, time: "09:30", kind: .sight, title: "Kiyomizu-dera", area: "Higashiyama", place: PromoSpot.kiyomizu),
        Stop(day: 1, time: "12:30", kind: .meal, title: "Ramen Kazan", area: "Kawaramachi", place: PromoSpot.ramen),
        Stop(day: 1, time: "14:30", kind: .sight, title: "Fushimi Inari Taisha", area: "Fushimi", place: PromoSpot.fushimi),
        Stop(day: 2, time: "09:00", kind: .sight, title: "Arashiyama Bamboo Grove", area: "Arashiyama", place: PromoSpot.bamboo),
        Stop(day: 2, time: "10:00", kind: .sight, title: "Tenryu-ji", area: "Arashiyama", place: PromoSpot.tenryuji),
        Stop(day: 2, time: "14:30", kind: .sight, title: "Kinkaku-ji", area: "Kita", place: PromoSpot.kinkakuji),
        Stop(day: 3, time: "09:00", kind: .sight, title: "Philosopher's Path", area: "Sakyo", place: PromoSpot.philosophers),
        Stop(day: 3, time: "10:30", kind: .sight, title: "Ginkaku-ji", area: "Sakyo", place: PromoSpot.ginkakuji),
    ]

    static var places: [String: Candidate] {
        Dictionary(stops.map { ($0.title, $0.place) }, uniquingKeysWith: { first, _ in first })
    }

    static func payload(stage: PromoStage) -> String {
        let plans = stops.map { stop in
            let date = PromoSeed.tripDay(stop.day, stage: stage) ?? ""
            return #"{"kind":"\#(stop.kind.rawValue)","title":"\#(stop.title)","startDate":"\#(date)","startTime":"\#(stop.time)","place":{"name":"\#(stop.title)","area":"\#(stop.area)"}}"#
        }
        return #"{"plans":[\#(plans.joined(separator: ","))]}"#
    }

    static func firstDayEnd(in payload: String) -> Int {
        let starts = payload.ranges(of: #"{"kind""#)
        let firstDay = stops.filter { $0.day == stops[0].day }.count
        guard starts.count > firstDay else { return payload.count }
        return payload.distance(from: payload.startIndex, to: starts[firstDay].lowerBound) + 40
    }

    static func morningSwap(day: String) -> String {
        let moves = [("Fushimi Inari Taisha", "08:00"), ("Kiyomizu-dera", "10:30"), ("Sannenzaka", "12:00"), ("Ramen Kazan", "13:00")]
        let changes = moves.map { #"{"plan":"\#($0.0)","date":"\#(day)","action":"reschedule","startTime":"\#($0.1)"}"# }
        return #"{"changes":[\#(changes.joined(separator: ","))]}"#
    }
}

extension PromoChat {
    func routeResolved(_ id: EntityID, stops: Int) -> Bool {
        guard let route = try? director.store.planRoute(messageId: id) else { return false }
        return route.stops.filter { $0.place != nil }.count >= stops
    }
}
#endif
