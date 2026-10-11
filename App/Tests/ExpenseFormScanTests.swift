import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class ExpenseFormScanTests: XCTestCase {
    private let bill = #"{"merchant":"FamilyMart","amount":"606","currency":"JPY","payer":"Zhou","consumers":["Zhou"],"included_tax":"48","place":{"name":"FamilyMart","branch":"Naha"}}"#
    private var store: LedgerStore!
    private var ledger: Ledger!
    private var blank: ExpenseDraft!
    private let pages = [ReceiptPage(original: Data([1]), image: Data([2]))]

    override func setUp() async throws {
        store = try LedgerStore.inMemory()
        ledger = try store.createLedger(name: "Okinawa", currency: "JPY", members: ["Zhou"], myName: "Mia").ledger
        let me = try XCTUnwrap(try store.participants(ledgerId: ledger.id).first)
        blank = ExpenseDraft(ledgerId: ledger.id, merchant: "", occurredAt: Date(timeIntervalSince1970: 1_790_000_000), currency: "JPY", lines: [],
                             payments: [PaymentDraft(me.id, amountMinor: 0)])
    }

    private func count(_ sql: String) throws -> Int {
        try store.writer.read { try Int.fetchOne($0, sql: sql) ?? 0 }
    }

    private func scan(_ fill: @escaping ExpenseFormScan.Fill) -> ExpenseFormScan {
        ExpenseFormScan(ledger: ledger, draft: blank, plans: [], store: store, fill: fill)
    }

    func testAScanSendsWhatWasEnteredAndReplacesTheFormWithTheReading() async throws {
        var sent: (form: [String: Any], pages: [Data])?
        let scan = scan { [bill] form, pages, _ in
            sent = (try XCTUnwrap(JSONSerialization.jsonObject(with: form) as? [String: Any]), pages)
            return ReceiptReadingResult(payload: bill, reply: "Filled in.")
        }
        scan.start(ExpenseFormEntry(payer: "Zhou", consumers: ["Zhou"], treat: .init(by: "Zhou", treated: ["Mia"])))
        scan.read(pages)
        XCTAssertEqual(scan.phase, .reading)
        await scan.finish()

        XCTAssertEqual(sent?.pages, [Data([2])])
        XCTAssertEqual(sent?.form["payer"] as? String, "Zhou")
        XCTAssertEqual((sent?.form["treat"] as? [String: Any])?["for"] as? [String], ["Mia"])
        XCTAssertNil(sent?.form["currency"])
        XCTAssertEqual(scan.phase, .filled)
        XCTAssertEqual(scan.revision, 1)
        XCTAssertEqual(scan.draft.merchant, "FamilyMart")
        XCTAssertEqual(scan.draft.totalMinor, 606)
        XCTAssertEqual(scan.draft.includedTaxMinor, 48)
        let zhou = try XCTUnwrap(try store.participants(ledgerId: ledger.id).first { $0.name == "Zhou" })
        XCTAssertEqual(scan.draft.payments.first?.participantId, zhou.id)
        XCTAssertEqual(scan.draft.lines.first?.consumers.map(\.participantId), [zhou.id])
    }

    func testSavingAFilledFormAttachesTheReceiptAndItsPlace() async throws {
        let scan = scan { [bill] _, _, _ in ReceiptReadingResult(payload: bill, reply: "") }
        scan.read(pages)
        await scan.finish()
        XCTAssertEqual(try count("SELECT COUNT(*) FROM receipt"), 0)

        XCTAssertTrue(try scan.save(scan.draft))
        XCTAssertEqual(try count("SELECT COUNT(*) FROM receipt r JOIN expense e ON e.id = r.expenseId WHERE e.placeQuery LIKE '%Naha%'"), 1)
        XCTAssertEqual(try count("SELECT COUNT(*) FROM receipt WHERE expenseId IS NULL"), 0)
    }

    func testAFailedScanLeavesTheFormAloneAndSavesWithoutAReceipt() async throws {
        let scan = scan { _, _, _ in ReceiptReadingResult(payload: nil, reply: "This is not a receipt.") }
        scan.read(pages)
        await scan.finish()
        XCTAssertEqual(scan.phase, .failed("This is not a receipt."))
        XCTAssertEqual(scan.revision, 0)
        XCTAssertEqual(scan.draft, blank)
        XCTAssertFalse(try scan.save(blank))
        XCTAssertEqual(try count("SELECT COUNT(*) FROM receipt"), 0)
    }

    func testRetryReadsTheSamePagesAgain() async throws {
        var attempts = 0
        let scan = scan { [bill] _, pages, _ in
            attempts += 1
            if attempts == 1 { throw ReceiptReadFailure(code: "network") }
            XCTAssertEqual(pages, [Data([2])])
            return ReceiptReadingResult(payload: bill, reply: "")
        }
        scan.read(pages)
        await scan.finish()
        guard case .failed = scan.phase else { return XCTFail("the first read did not fail") }
        scan.retry()
        await scan.finish()
        XCTAssertEqual(scan.phase, .filled)
    }
}
