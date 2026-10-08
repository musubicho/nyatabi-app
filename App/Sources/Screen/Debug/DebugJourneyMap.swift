import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

/// Explicitly launched QA fixture in the existing isolated sample database.
@MainActor enum DebugJourneyMap {
    static func makeDailyMap() throws -> UIViewController? {
        guard DeveloperMode.isSandbox else { return nil }
        let store = AppServices.store
        let (ledger, me) = try store.createLedger(name: "Daily Map QA", currency: "JPY", myName: "QA")
        let expense = try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "Daily map coffee", occurredAt: .now, currency: "JPY",
            lines: [LineDraft(name: "Coffee", amountMinor: 600, consumers: [ConsumerDraft(me.id)])], payments: [PaymentDraft(me.id, amountMinor: 600)]))
        try store.setExpensePlace(expenseId: expense.id, candidate: Candidate(name: "QA Cafe", latitude: 26.6944, longitude: 127.8779))
        return LedgerViewController(ledger: ledger)
    }

    static func makeProposalMap() throws -> UIViewController? {
        guard DeveloperMode.isSandbox else { return nil }
        let store = AppServices.store
        let (ledger, _) = try store.createLedger(name: "Proposal Map QA", currency: "JPY", myName: "QA")
        let payload = #"{"plans":[{"kind":"sight","title":"Aquarium","place":{"name":"Aquarium"},"startDate":"2026-10-13","startTime":"09:00"},{"kind":"meal","title":"Bise Lunch","place":{"name":"Bise Lunch"},"startDate":"2026-10-13","startTime":"12:00"}]}"#
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        try store.appendProposal(conversationId: conversation, payload: payload)
        guard let messageId = try store.writer.read({ try EntityID.fetchOne($0, sql: "SELECT id FROM message WHERE conversationId = ? AND kind = 'proposal'", arguments: [conversation.description]) }) else { return nil }
        // Deterministic cached estimates for UI regression, not live MapKit evidence.
        try store.savePlanRoute(PlanRoute(stops: [
            .init(item: 0, place: Candidate(name: "Aquarium", latitude: 26.6944, longitude: 127.8779)),
            .init(item: 1, place: Candidate(name: "Bise Lunch", latitude: 26.705, longitude: 127.880)),
        ], legs: [.init(from: 0, to: 1, times: [.walk: 900, .car: 240], noRoute: [.transit])]), messageId: messageId)
        let model = PlanRouteModel(messageId: messageId, items: try PlanProposal.decode(payload).plans, ledger: ledger, store: store)
        model.start()
        return PlanRouteMapViewController(model: model)
    }

    static func make(cachedEstimates: Bool = false) throws -> UIViewController? {
        guard DeveloperMode.isSandbox else { return nil }
        let store = AppServices.store
        // Relaunch checks pass -debug.reuseFixture so per-ledger preferences (journey layers) apply to the same ledger again.
        if UserDefaults.standard.bool(forKey: "debug.reuseFixture"),
           let existing = try store.writer.read({ try Ledger.filter(Column("name") == "Journey Map QA" && Column("deletedAt") == nil).order(Column("createdAt").desc).fetchOne($0) }) {
            let controller = LedgerViewController(ledger: existing)
            controller.journeyTarget = "2026-10-13"
            return controller
        }
        let (ledger, me) = try store.createLedger(name: "Journey Map QA", currency: "JPY", startsOn: "2026-10-12", endsOn: "2026-11-12", myName: "QA")
        try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo")
        func place(_ name: String, _ lat: Double, _ lon: Double) -> Candidate { Candidate(name: name, latitude: lat, longitude: lon) }
        let aquarium = place("Churaumi Aquarium", 26.6944, 127.8779)
        let lunch = place("Bise Lunch", 26.705, 127.880)
        let hotel = place("Motobu Hotel", 26.684, 127.881)
        @discardableResult func add(_ title: String, _ time: String?, _ location: Candidate?, kind: PlanKind = .sight,
                                   date: String? = "2026-10-13", endDate: String? = nil, endTime: String? = nil, end: Candidate? = nil) throws -> Plan {
            try store.savePlan(id: nil, PlanDraft(ledgerId: ledger.id, kind: kind, title: title, startDate: date, startTime: time,
                                                endDate: endDate, endTime: endTime, timeZone: "Asia/Tokyo"), place: location, endPlace: end)
        }
        try add("Motobu Hotel", "16:00", hotel, kind: .lodging, date: "2026-10-12", endDate: "2026-10-15", endTime: "10:00")
        let visit = try add("Churaumi Aquarium", "09:00", aquarium)
        try add("Bise Lunch", "12:00", lunch, kind: .meal)
        try add("Kouri Island", "14:00", place("Kouri Island", 26.696, 128.017))
        try add("Time to explore", nil, place("Emerald Beach", 26.701, 127.875))
        try add("Unresolved stop", "09:00", nil, date: "2026-10-14")
        try add("Return to aquarium", "12:00", aquarium, date: "2026-10-14")
        try add("Lunch again", "14:00", lunch, kind: .meal, date: "2026-10-14")
        try add("Want to visit", nil, place("Nakijin Castle", 26.691, 127.930), date: nil)
        try add("Night train", "23:00", place("Naha Station", 26.212, 127.681), kind: .train, date: "2026-10-15", endDate: "2026-10-16", endTime: "07:00", end: aquarium)
        let canceled = try add("Canceled cafe", "11:00", lunch)
        try store.setPlanCanceled(id: canceled.id, true)
        let expense = try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "Aquarium tickets", occurredAt: LocalClock.instant("2026-10-01", "10:00", "Asia/Tokyo")!, timeZone: "Asia/Tokyo", currency: "JPY",
                                                         lines: [LineDraft(name: "Tickets", amountMinor: 2200, consumers: [ConsumerDraft(me.id)])], payments: [PaymentDraft(me.id, amountMinor: 2200)]))
        try store.setExpensePlan(expenseId: expense.id, planId: visit.id)
        try store.setExpensePlace(expenseId: expense.id, candidate: aquarium)
        let fresh = try store.writer.read { try Ledger.fetchOne($0, key: ledger.id)! }
        if cachedEstimates {
            let (plans, places) = try store.writer.read { db in
                try (LedgerStore.fetchPlans(db, ledgerId: ledger.id), LedgerStore.fetchPlaces(db, ledgerId: ledger.id))
            }
            let day = JourneyMapDay(date: "2026-10-13", plans: plans, places: Dictionary(uniqueKeysWithValues: places.map { ($0.id, $0) }), timeZone: "Asia/Tokyo")
            var cache = JourneyRouteCache()
            for leg in day.legs where leg.transport == nil {
                var estimate = JourneyRouteCache.Estimate()
                estimate.times = [.walk: 900, .car: 240]
                estimate.noRoute = [.transit]
                cache.estimates[leg.cacheKey] = estimate
            }
            try store.saveJourneyRouteCache(cache, ledgerId: ledger.id)
        }
        let controller = LedgerViewController(ledger: fresh)
        controller.journeyTarget = "2026-10-13"
        return controller
    }
}
