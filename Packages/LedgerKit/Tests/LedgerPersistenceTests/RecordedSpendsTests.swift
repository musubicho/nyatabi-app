import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

@Suite struct RecordedSpendsTests {
    // Spends a day either side of the window come back, so a lunch logged hours later can still match its stay by place.
    @Test func thisLedgersLiveSpendsAroundTheWindowComeWithTheirPoint() throws {
        let store = try LedgerStore.inMemory()
        let (osaka, me) = try store.createLedger(name: "大阪", currency: "JPY", members: [], myName: "喵")
        let (tokyo, other) = try store.createLedger(name: "东京", currency: "JPY", members: [], myName: "喵")
        let noon = Date(timeIntervalSince1970: 1_798_167_600)
        func spend(_ ledger: Ledger, _ payer: Participant, _ title: String, _ at: Date, at point: GeoPoint? = nil) throws -> Expense {
            var draft = QuickExpense.draft(ledgerId: ledger.id, payer: payer.id, participants: [payer.id], amountMinor: 1200, currency: "JPY",
                                           category: "food", title: title, occurredAt: at)
            draft.location = point.map { Location(latitude: $0.latitude, longitude: $0.longitude, source: .manual) }
            return try store.createExpense(draft)
        }
        _ = try spend(osaka, me, "Ramen", noon, at: GeoPoint(latitude: 34.67, longitude: 135.5))
        _ = try spend(osaka, me, "Later", noon.addingTimeInterval(5 * 3600))
        _ = try spend(osaka, me, "Next week", noon.addingTimeInterval(7 * 24 * 3600))
        let deleted = try spend(osaka, me, "Deleted", noon)
        try store.deleteExpense(id: deleted.id)
        _ = try spend(tokyo, other, "Elsewhere", noon)
        let spends = try store.recordedSpends(ledgerId: osaka.id, in: DateInterval(start: noon.addingTimeInterval(-60), end: noon.addingTimeInterval(3600)))
        #expect(spends.map(\.merchant) == ["Ramen", "Later"] && spends[0].total == Money(minor: 1200, currency: "JPY"))
        #expect(spends[0].point == GeoPoint(latitude: 34.67, longitude: 135.5) && spends[1].point == nil)
    }
}
