import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ReceiptMediaTests: XCTestCase {
    private func receipt(recorded: Bool, thumbhash: String? = nil) throws -> Receipt {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
        var receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: Data([2]))
        receipt.expenseId = recorded ? EntityID(rawValue: 9) : nil
        receipt.thumbhash = thumbhash
        return receipt
    }

    func testEveryPageCarriesTheReceiptHeader() throws {
        let page = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 20)).image { _ in }
        let viewer = ReceiptMedia.viewer(pages: [page, page], receipt: try receipt(recorded: false), onOpenExpense: {})
        XCTAssertEqual(viewer.items.count, 2)
        XCTAssertTrue(viewer.items.allSatisfy { $0.header?.title == String(localized: "Receipt") && $0.label == String(localized: "Receipt") })
        XCTAssertNil(viewer.primaryAction)
    }

    func testARecordedReceiptOffersToOpenItsExpense() throws {
        let opened = expectation(description: "opens the expense")
        let viewer = ReceiptMedia.viewer(pages: [UIImage()], receipt: try receipt(recorded: true), onOpenExpense: { opened.fulfill() })
        XCTAssertEqual(viewer.primaryAction?.title, String(localized: "Open Expense"))
        viewer.primaryAction?.handler(viewer.items[0])
        wait(for: [opened], timeout: 2)
    }

    func testAReceiptOnAnotherMembersPhoneShowsItsThumbHash() throws {
        XCTAssertNil(ReceiptMedia.placeholder(try receipt(recorded: true)))
        XCTAssertNotNil(ReceiptMedia.placeholder(try receipt(recorded: true, thumbhash: "HBkSHYSIeHiPiHh8eJd4eTN0EEQG")))
    }
}
