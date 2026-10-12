#if DEBUG
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension PromoScene {
    static let ep1Plan = PromoScene(id: "ep1-plan", stage: .upcoming, beat: 7, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director, places: PromoPlan.places)
        guard let composer = director.require((director.top as? LedgerViewController)?.bottomBar, "the trip screen is not on top"),
              await chat.send(PromoContent.current.planPrompt, from: composer) != nil else { return }
        let payload = PromoPlan.payload(stage: .upcoming)
        guard let id = await chat.card("propose_plans", payload: payload, lead: 0.2, chunk: 60, tick: 0.03,
                                       hold: (PromoPlan.firstDayEnd(in: payload), 1.2)) else { return }
        guard await chat.until(seconds: 3, { chat.routeResolved(id, stops: PromoPlan.stops.count) }) else {
            return director.fail("the route map did not place every stop")
        }
        let add = String(localized: "Add \(PromoPlan.stops.count)")
        guard await chat.shown(add) else { return }
        await director.wait(0.35)
        guard await chat.press(add, "accept") else { return }
        director.mark("accepted")
        guard await chat.accepted(id) else { return }
        director.mark("receipt")
    } setup: { store, cast in
        let titles = Set(PromoPlan.stops.map(\.title))
        let plans = try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: cast.trip.id) }
        for plan in plans where titles.contains(plan.title) { try store.deletePlan(id: plan.id) }
    }

    static let ep1Adjust = PromoScene(id: "ep1-adjust", stage: .upcoming, beat: 6, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director)
        let apply = String(localized: "Apply \(PromoContent.current.adjustMoves.count)")
        guard let ledger = director.require(director.top as? LedgerViewController, "the trip screen is not on top"),
              let day = director.require(PromoSeed.tripDay(1, stage: .upcoming), "no date for Day 2"),
              await chat.send(PromoContent.current.adjustPrompt, from: ledger.bottomBar) != nil,
              let id = await chat.card("propose_plan_changes", payload: PromoPlan.morningSwap(day: day), lead: 0.2, chunk: 30),
              await chat.shown(apply) else { return }
        await director.wait(0.3)
        ledger.journeyTarget = day
        ledger.didPositionJourney = false
        guard await chat.press(apply, "accept") else { return }
        director.mark("accepted")
        guard await chat.accepted(id) else { return }
        director.mark("receipt")
        await director.wait(0.45)
        chat.back()
    }
}

enum PromoPlan {
    struct Stop {
        var day: Int
        var time: String
        var kind: PlanKind
        var title: String
        var area: String
        var place: Candidate
    }

    static var stops: [Stop] { PromoWorld.current == .bangkok ? bangkokStops : kansaiStops }

    private static let kansaiStops: [Stop] = [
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
        let changes = PromoContent.current.adjustMoves.map {
            #"{"plan":"\#($0.plan)","date":"\#(day)","action":"reschedule","startTime":"\#($0.time)"}"#
        }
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
