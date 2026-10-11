import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func place(_ store: LedgerStore, _ ledgerId: EntityID, _ name: String, _ latitude: Double) throws -> Place {
    try store.writer.write { try LedgerStore.upsertPlace($0, ledgerId: ledgerId, candidate: Candidate(name: name, latitude: latitude, longitude: 135.7)) }
}

private func spend(_ store: LedgerStore, _ ledgerId: EntityID, _ me: Participant, at iso: String, category: String, place: Candidate) throws -> Expense {
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledgerId, merchant: place.name, category: category, occurredAt: ISO8601DateFormatter().date(from: iso)!, currency: "JPY",
        lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 100)]
    ))
    try store.setExpensePlace(expenseId: expense.id, candidate: place)
    return expense
}

@Test func tripSuggestionsListEachUsedPlaceOnceInTripOrder() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "京都", currency: "JPY", startsOn: "2027-01-08", endsOn: "2027-01-12", myName: "innei")
    let hotel = try place(store, ledger.id, "Hotel Granvia", 34.98)
    let shrine = try place(store, ledger.id, "Fushimi Inari", 34.96)
    _ = try place(store, ledger.id, "Never Used", 35.1)
    _ = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .lodging, title: "Stay", placeId: hotel.id, startDate: "2027-01-08", endDate: "2027-01-12"))
    _ = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Shrine", placeId: shrine.id, startDate: "2027-01-11"))
    let dropped = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Dropped", placeId: try place(store, ledger.id, "Dropped Plan", 35.2).id, startDate: "2027-01-09"))
    try store.deletePlan(id: dropped.id)
    let market = Candidate(name: "Nishiki Market", latitude: 35.005, longitude: 135.76, providerId: "nishiki")
    _ = try spend(store, ledger.id, me, at: "2027-01-12T03:00:00Z", category: "food", place: market)
    _ = try spend(store, ledger.id, me, at: "2027-01-09T16:00:00Z", category: "food", place: market)
    let deleted = try spend(store, ledger.id, me, at: "2027-01-09T02:00:00Z", category: "shopping",
                            place: Candidate(name: "Deleted Shop", latitude: 35.3, longitude: 135.7))
    try store.deleteExpense(id: deleted.id)

    let suggestions = try store.writer.read { try LedgerStore.fetchTripPlaceSuggestions($0, ledgerId: ledger.id, timeZone: tokyo) }

    #expect(suggestions.map(\.place.name) == ["Hotel Granvia", "Nishiki Market", "Fushimi Inari"])
    #expect(suggestions.map(\.day) == ["2027-01-08", "2027-01-10", "2027-01-11"])
    #expect(suggestions[0].planKind == .lodging)
    #expect(suggestions[1].category == "food")
    #expect(suggestions[1].planKind == nil)
}

@Test func recentPlacesComeFromOtherOpenLedgersNewestFirstWithoutRepeats() throws {
    let store = try LedgerStore.inMemory()
    try store.setBillingAccess(proExpiresAt: Date().addingTimeInterval(3600))
    let (current, _) = try store.createLedger(name: "Now", currency: "JPY", myName: "innei")
    let (past, _) = try store.createLedger(name: "Past", currency: "JPY", myName: "innei")
    let (again, _) = try store.createLedger(name: "Again", currency: "JPY", myName: "innei")
    let (locked, _) = try store.createLedger(name: "Locked", currency: "JPY", myName: "innei")
    let (gone, _) = try store.createLedger(name: "Gone", currency: "JPY", myName: "innei")
    let stamps: [(Place, String)] = [
        (try place(store, current.id, "Here", 35.0), "2027-01-09"),
        (try place(store, past.id, "Arabica", 35.01), "2027-01-01"),
        (try place(store, past.id, "Kiyomizu", 35.02), "2027-01-03"),
        (try place(store, again.id, "Arabica", 35.01), "2027-01-02"),
        (try place(store, locked.id, "Secret", 35.03), "2027-01-08"),
        (try place(store, gone.id, "Removed", 35.04), "2027-01-07"),
    ]
    try store.writer.write { db in
        for (place, day) in stamps {
            try db.execute(sql: "UPDATE place SET updatedAt = ? WHERE id = ?", arguments: [ISO8601DateFormatter().date(from: day + "T00:00:00Z")!, place.id.description])
        }
        try db.execute(sql: "UPDATE ledger SET deletedAt = ? WHERE id = ?", arguments: [Date(), gone.id.description])
    }

    let recent = try store.writer.read { try LedgerStore.fetchRecentPlaces($0, excluding: [current.id, locked.id], limit: 5) }

    #expect(recent.map(\.name) == ["Kiyomizu", "Arabica"])
}
