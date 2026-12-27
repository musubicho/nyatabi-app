import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ImportProposalCardTests: XCTestCase {
    private func texts(in view: UIView) -> [String] {
        ((view as? UILabel)?.text.map { [$0] } ?? []) + view.subviews.flatMap(texts)
    }

    private func card(_ payload: String, people: [String]) throws -> [String] {
        let preview = try ImportPreview(try ImportProposal.decode(payload), people: people, settlement: "JPY", rates: [:])
        let summary = ImportProposalCardConfiguration.Summary(preview: preview, ledgerName: "Tokyo", isNew: true, isTrip: true, people: people.count, fetchedRates: [])
        return texts(in: ImportProposalCardContentView(configuration: ImportProposalCardConfiguration(
            summary: .success(summary), state: .pending, importing: false, onImport: {}, onDismiss: {}, onShowRows: {}, onOpen: nil)))
    }

    // A sheet's total rows are skipped for one reason; the card names it once with its count, not once per row.
    func testSkippedRowsAreCountedAndTheirReasonsGrouped() throws {
        let expenses = (1...60).map { #"{"row":\#($0 + 1),"merchant":"Item \#($0)","amount":"100","currency":"JPY","payer":"Innei","occurred_at":"2026-09-12"}"# }
        let skipped = [#"{"row":62,"reason":"Total row"}"#, #"{"row":70,"reason":"Total row"}"#, #"{"row":80,"reason":"Total row"}"#, #"{"row":5,"reason":"Refunded"}"#]
        let payload = #"{"file":"F1","expenses":[\#(expenses.joined(separator: ","))],"unrecognized":[\#(skipped.joined(separator: ","))]}"#
        let shown = try card(payload, people: ["Innei"])
        XCTAssertTrue(shown.contains { $0.contains("4") && $0.contains("skipped") }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.contains("Total row ×3") && $0.contains("Refunded") }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.contains("6,000") }, "the total of the 60 rows: \(shown)")
    }

    // An AA sheet: the card says who the file leaves owed, the number people check the sheet by.
    func testSaysWhoIsOwedTheMost() throws {
        let payload = #"{"file":"F1","expenses":[{"row":2,"merchant":"Hotel","amount":"30000","currency":"JPY","payer":"Ana","occurred_at":"2026-09-12"},{"row":3,"merchant":"Taxi","amount":"3000","currency":"JPY","payer":"Innei","occurred_at":"2026-09-13"}]}"#
        let shown = try card(payload, people: ["Innei", "Ana", "Ben"])
        // Ana paid 30,000 of 33,000 and bears 11,000.
        XCTAssertTrue(shown.contains { $0.contains("Ana") && $0.contains("19,000") }, "\(shown)")
    }
}
