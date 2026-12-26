import LedgerDomain
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ImportProposalCardTests: XCTestCase {
    private func texts(in view: UIView) -> [String] {
        ((view as? UILabel)?.text.map { [$0] } ?? []) + view.subviews.flatMap(texts)
    }

    // A real export has more rows than the card lists; the skipped ones must still all be there to read.
    func testSkippedRowsShowWhenTheFileHasMoreRowsThanTheCardLists() throws {
        let expenses = (1...60).map { #"{"row":\#($0 + 1),"merchant":"Item \#($0)","amount":"100","currency":"JPY","payer":"Innei","occurred_at":"2026-09-12"}"# }
        let payload = #"{"file":"F1","expenses":[\#(expenses.joined(separator: ","))],"unrecognized":[{"row":62,"reason":"Repayment"},{"row":63,"reason":"Total"}]}"#
        let summary = ImportProposalCardConfiguration.summary(try ImportProposal.decode(payload), ledgerName: "Tokyo")
        let view = ImportProposalCardContentView(configuration: ImportProposalCardConfiguration(
            summary: .success(summary), state: .pending, importing: false, expanded: true,
            onImport: {}, onDismiss: {}, onToggle: {}, onOpen: nil))
        let shown = texts(in: view)
        XCTAssertTrue(shown.contains { $0.contains("62") && $0.contains("Repayment") }, "\(shown)")
        XCTAssertTrue(shown.contains { $0.contains("63") && $0.contains("Total") })
        XCTAssertTrue(shown.contains { $0.contains("20") && $0.contains("more") }, "40 of 60 expense rows, then the count of the rest")
    }
}
