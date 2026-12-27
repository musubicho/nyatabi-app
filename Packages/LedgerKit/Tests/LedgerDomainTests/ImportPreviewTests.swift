import Foundation
import LedgerDomain
import Testing

private func card(_ expenses: [[String: Any]], newLedger: [String: Any]? = nil, unrecognized: [[String: Any]] = []) throws -> ImportProposal {
    var object: [String: Any] = ["file": "F1", "expenses": expenses, "unrecognized": unrecognized]
    if let newLedger { object["new_ledger"] = newLedger }
    return try ImportProposal.decode(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
}

private var trip: [String: Any] { ["name": "Japan", "members": ["Ana", "Ben"], "currency": "CNY", "myName": "Innei"] }

@Suite struct ImportPreviewTests {
    // A mixed-currency AA sheet: each person's paid, share and balance in the settlement currency at the given rates.
    @Test func balancesInTheSettlementCurrency() throws {
        let proposal = try card([
            ["row": 4, "merchant": "Hotel", "amount": "300", "currency": "USD", "payer": "Ana", "occurred_at": "2026-09-15", "category": "lodging"],
            ["row": 2, "merchant": "Flight", "amount": "2000", "currency": "CNY", "payer": "Innei", "consumers": ["Innei", "Ana"], "occurred_at": "2026-09-15", "category": "flights"],
            ["row": 3, "merchant": "Ramen", "amount": "3000", "currency": "JPY", "payer": "Ben", "occurred_at": "2026-09-16T19:30", "category": "food",
             "shares": [["member": "Ben", "amount": "1000"], ["member": "Innei", "amount": "2000"]]],
        ], newLedger: trip)
        let preview = try ImportPreview(proposal, people: ["Innei", "Ana", "Ben"], settlement: "CNY", rates: ["USD": 7, "JPY": 0.05])

        #expect(preview.total == Money(minor: 425_000, currency: "CNY"))
        #expect(preview.missingRates.isEmpty)
        #expect(preview.firstDay == "2026-09-15" && preview.lastDay == "2026-09-16")
        let people = try #require(preview.people)
        let byName = Dictionary(uniqueKeysWithValues: people.map { ($0.name, $0) })
        // Hotel 2100 split three ways, flight 2000 between Innei and Ana, ramen 150 as 50 Ben / 100 Innei.
        #expect(byName["Innei"]?.paid == Money(minor: 200_000, currency: "CNY"))
        #expect(byName["Innei"]?.share == Money(minor: 180_000, currency: "CNY"))
        #expect(byName["Ana"]?.net == Money(minor: 40_000, currency: "CNY"))
        #expect(byName["Ben"]?.net == Money(minor: -60_000, currency: "CNY"))
        #expect(people.reduce(Int64(0)) { $0 + $1.net.minor } == 0)
        #expect(preview.categories.first?.category == "lodging")
        // Rows run by day, then by their row in the file.
        #expect(preview.rows.map(\.row) == [2, 4, 3])
        #expect(preview.rows[1].consumers == ["Innei", "Ana", "Ben"])
        #expect(preview.rows[2].amount == Money(minor: 3000, currency: "JPY"))
    }

    // Without a rate the card can't add currencies up: no total and no balances, but each currency's own sum.
    @Test func missingRateKeepsPerCurrencyTotals() throws {
        let proposal = try card([
            ["row": 2, "merchant": "Taxi", "amount": "12.50", "currency": "EUR", "payer": "Ana", "occurred_at": "2026-05-01"],
            ["row": 3, "merchant": "Tram", "amount": "3", "currency": "EUR", "payer": "Ben", "occurred_at": "2026-05-02"],
            ["row": 5, "merchant": "Book", "amount": "800", "currency": "JPY", "payer": "Innei", "occurred_at": "2026-05-02"],
        ], newLedger: trip, unrecognized: [["row": 4, "reason": "Refund of row 3"]])
        let preview = try ImportPreview(proposal, people: ["Innei", "Ana", "Ben"], settlement: "EUR", rates: [:])

        #expect(preview.total == nil)
        #expect(preview.missingRates == ["JPY"])
        #expect(preview.people == nil)
        #expect(preview.totals == [Money(minor: 1550, currency: "EUR"), Money(minor: 800, currency: "JPY")])
        #expect(preview.skipped.map(\.row) == [4] && preview.skipped.map(\.reason) == ["Refund of row 3"])
        #expect(preview.days == 2)
    }

    // A row the ledger can't take (a payer nobody in it has) fails the preview the way Import would.
    @Test func unknownPayerFailsLikeImport() throws {
        let proposal = try card([["row": 7, "merchant": "Taxi", "amount": "10", "currency": "CNY", "payer": "Carol"]], newLedger: trip)
        let error = #expect(throws: ImportPreview.RowError.self) {
            try ImportPreview(proposal, people: ["Innei", "Ana", "Ben"], settlement: "CNY", rates: [:])
        }
        #expect(error?.row == 7 && error?.error == .unknownMember("Carol"))
    }
}
