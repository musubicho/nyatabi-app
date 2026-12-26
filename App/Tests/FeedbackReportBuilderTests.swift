import LedgerDomain
import LedgerSync
import XCTest
@testable import Nyatabi

final class FeedbackReportBuilderTests: XCTestCase {
    private func card(_ id: String, payload: String = "{}") -> FeedbackReport.Card {
        FeedbackReport.Card(id: id, kind: "planChanges", state: "accepted", createdAt: "2026-12-26T10:41:00Z", payload: payload)
    }

    private func draft(cards: [String]) -> String {
        let draft: [String: Any] = ["title": "Card said updated, place did not change", "happened": "Confirmed the change",
                                    "expected": "The place moves", "actual": "The place stayed", "cards": cards]
        return String(decoding: try! JSONSerialization.data(withJSONObject: draft), as: UTF8.self)
    }

    func testTheReportCarriesTheNamedCardsInOrderAndNothingElse() throws {
        let id = EntityID(rawValue: 32_480_352_512_734_999)
        let found = [card("3"), card("1"), card("9")]
        let report = try FeedbackReportBuilder.report(id: id, payload: draft(cards: ["1", "2", "3"]), found: found, env: ["aiSource": "cloud", "model": nil], diagnostics: nil)
        XCTAssertEqual(report.clientId, "32480352512734999")
        XCTAssertEqual(report.title, "Card said updated, place did not change")
        XCTAssertEqual(report.report, .init(happened: "Confirmed the change", expected: "The place moves", actual: "The place stayed"))
        XCTAssertEqual(report.cards.map(\.id), ["1", "3"])
        XCTAssertEqual(report.env, ["aiSource": "cloud", "model": nil])
        XCTAssertNil(report.diagnostics)
    }

    func testCardsStopAtFiveAndLongPayloadsAreCut() throws {
        let ids = (1...7).map(String.init)
        let long = String(repeating: "x", count: 30_000)
        let report = try FeedbackReportBuilder.report(id: EntityID(), payload: draft(cards: ids), found: ids.map { card($0, payload: long) }, env: [:], diagnostics: nil)
        XCTAssertEqual(report.cards.map(\.id), ["1", "2", "3", "4", "5"])
        XCTAssertEqual(report.cards.first?.payload?.count, FeedbackReportBuilder.payloadLimit)
    }

    // Five large import cards in CJK and emoji with full diagnostics: every payload stays within the server's 20,000 UTF-16 units,
    // and the encoded report within its 256 KB body limit.
    func testTheWorstCaseReportFitsTheServerLimits() throws {
        let ids = (1...5).map(String.init)
        let heavy = String(repeating: #"{"name":"漢字の行😀","note":"\"quoted\""},"#, count: 3_000)
        let records = (0..<4_000).map { #"{"at":"2026-12-26T10:00:00Z","operation":"relay","n":\#($0)}"# }.joined(separator: "\n")
        let report = try FeedbackReportBuilder.report(id: EntityID(), payload: draft(cards: ids), found: ids.map { card($0, payload: heavy) },
                                                      env: [:], diagnostics: "Nyatabi diagnostics\n\n" + records)
        XCTAssertEqual(report.cards.count, 5)
        for card in report.cards { XCTAssertLessThanOrEqual(card.payload?.utf16.count ?? 0, 20_000) }
        XCTAssertLessThan(try JSONEncoder().encode(report).count, 256 * 1024)
    }

    func testDiagnosticsKeepTheHeaderAndTheNewestRecordsWithinTheCap() throws {
        let header = "Nyatabi diagnostics\nApp: 1.4.0 (88)\n"
        let records = (0..<2_000).map { #"{"at":"2026-12-26T10:00:00Z","n":\#($0)}"# }
        let text = header + "\n" + records.joined(separator: "\n")
        let trimmed = FeedbackReportBuilder.trim(text)
        XCTAssertLessThanOrEqual(trimmed.utf8.count, FeedbackReportBuilder.diagnosticsLimit)
        XCTAssertTrue(trimmed.hasPrefix("Nyatabi diagnostics\nApp: 1.4.0 (88)"))
        XCTAssertTrue(trimmed.hasSuffix(records.last!))
        XCTAssertFalse(trimmed.contains(records.first!))
        XCTAssertEqual(FeedbackReportBuilder.trim("short"), "short")
        let report = try FeedbackReportBuilder.report(id: EntityID(), payload: draft(cards: []), found: [], env: [:], diagnostics: text)
        XCTAssertEqual(report.diagnostics, trimmed)
    }
}
