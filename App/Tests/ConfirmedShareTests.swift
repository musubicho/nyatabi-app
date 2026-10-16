import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ConfirmedShareTests: XCTestCase {
    private var root: URL!
    private var store: LedgerStore!
    private var ledger: Ledger!
    private let payload = #"{"merchant":"Lunch","amount":"1200","currency":"JPY","payer":"Me","items":[{"name":"Noodles","amount":"1000"},{"name":"Tea","amount":"200"}]}"#

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        store = try LedgerStore.inMemory()
        ledger = try store.createLedger(name: "Trip", currency: "JPY", members: ["Friend"], myName: "Me").ledger
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func confirmation(_ payload: String? = nil) throws -> ConfirmedReceipt {
        let context = try ShareReceiptContext(actorId: store.actorId, ledger: ledger, participants: store.participants(ledgerId: ledger.id), rates: [], facts: Data())
        return try context.confirmation(payload ?? self.payload, at: Date(timeIntervalSince1970: 1_792_000_000))
    }

    private var image: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
    }

    func testConfirmedReceiptImportsWithoutAnotherReadingOrConfirmation() throws {
        let receipt = try confirmation()
        let original = image
        try SharedReceiptInbox.save(receipt, pages: [original, original], in: root)
        let directory = try XCTUnwrap(SharedReceiptInbox.pending(in: root).first)
        try ShareImport.importConfirmed(at: directory, store: store)
        let stored = try store.writer.read { try XCTUnwrap(Receipt.fetchOne($0, key: receipt.id.description)) }
        let expense = try store.editableExpense(id: XCTUnwrap(stored.expenseId)).draft
        XCTAssertEqual(expense.totalMinor, 1200)
        XCTAssertEqual(expense.merchant, "Lunch")
        XCTAssertEqual(expense.occurredAt, receipt.readAt)
        XCTAssertEqual(expense.lines.map(\.name), ["Noodles", "Tea"])
        XCTAssertEqual(try store.receiptImages(id: receipt.id), [original, original])
        XCTAssertNil(try store.writer.read { try LedgerStore.receiptReading($0, receiptId: receipt.id) })
        XCTAssertTrue(SharedReceiptInbox.pending(in: root).isEmpty)
    }

    func testRetryAfterCommitCannotCreateAnotherExpense() throws {
        let receipt = try confirmation()
        let pages = [ReceiptPage(original: image, image: image)]
        let first = try store.importConfirmedReceipt(receipt, pages: pages)
        let second = try store.importConfirmedReceipt(receipt, pages: pages)
        XCTAssertEqual(first, second)
        XCTAssertEqual(try store.writer.read { try Expense.fetchCount($0) }, 1)
        XCTAssertEqual(try store.writer.read { try Receipt.fetchCount($0) }, 1)
    }

    func testMissingPageKeepsTheWholeConfirmationAndDoesNotRecordPartialReceipt() throws {
        let receipt = try confirmation()
        try SharedReceiptInbox.save(receipt, pages: [image, image], in: root)
        let directory = try XCTUnwrap(SharedReceiptInbox.pending(in: root).first)
        try FileManager.default.removeItem(at: directory.appending(path: "page-1"))
        XCTAssertThrowsError(try ShareImport.importConfirmed(at: directory, store: store))
        XCTAssertEqual(SharedReceiptInbox.pending(in: root), [directory])
        XCTAssertEqual(try store.writer.read { try Expense.fetchCount($0) }, 0)
    }

    func testDeletedLedgerDoesNotFallBackToAnotherLedgerOrLoseReceipt() throws {
        let receipt = try confirmation()
        try SharedReceiptInbox.save(receipt, pages: [image], in: root)
        let directory = try XCTUnwrap(SharedReceiptInbox.pending(in: root).first)
        try store.deleteLedger(id: ledger.id)
        _ = try store.createLedger(name: "Other", currency: "JPY", myName: "Me")
        XCTAssertThrowsError(try ShareImport.importConfirmed(at: directory, store: store))
        XCTAssertEqual(SharedReceiptInbox.pending(in: root), [directory])
        XCTAssertEqual(try store.writer.read { try Expense.fetchCount($0) }, 0)
    }

    func testRenamedPersonKeepsTheConfirmedPayerIdentity() throws {
        let receipt = try confirmation()
        let payer = try XCTUnwrap(receipt.participants.first { $0.name == "Me" })
        try store.writer.write { try $0.execute(sql: "UPDATE participant SET name = 'Renamed' WHERE id = ?", arguments: [payer.id]) }
        let id = try store.importConfirmedReceipt(receipt, pages: [ReceiptPage(original: image, image: image)])
        XCTAssertEqual(try store.editableExpense(id: id).draft.payments.first?.participantId, payer.id)
    }

    func testWrongActorAndInvalidTotalsCannotBeRecorded() throws {
        XCTAssertThrowsError(try confirmation(payload.replacingOccurrences(of: "1200", with: "1300")))
        var receipt = try confirmation()
        receipt.actorId = EntityID()
        XCTAssertThrowsError(try store.importConfirmedReceipt(receipt, pages: [ReceiptPage(original: image, image: image)]))
        XCTAssertEqual(try store.writer.read { try Expense.fetchCount($0) }, 0)
    }

    func testForeignCurrencyRequiresRateAndImportsItAtomically() throws {
        var receipt = try confirmation(payload.replacingOccurrences(of: "JPY", with: "CNY"))
        let pages = [ReceiptPage(original: image, image: image)]
        XCTAssertThrowsError(try store.importConfirmedReceipt(receipt, pages: pages))
        XCTAssertEqual(try store.writer.read { try Receipt.fetchCount($0) }, 0)
        receipt.rate = ExchangeRate(ledgerId: ledger.id, base: "JPY", currency: "CNY", rate: 20, source: .manual, updatedAt: Date())
        _ = try store.importConfirmedReceipt(receipt, pages: pages)
        XCTAssertEqual(try store.writer.read { try LedgerStore.fetchRates($0, ledgerId: ledger.id).first { $0.currency == "CNY" }?.rate }, 20)
    }

    func testIncompleteWritesAreNotVisibleToImporter() throws {
        let directory = root.appending(path: "unfinished")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try image.write(to: directory.appending(path: "page-0"))
        XCTAssertTrue(SharedReceiptInbox.pending(in: root).isEmpty)
    }
}
