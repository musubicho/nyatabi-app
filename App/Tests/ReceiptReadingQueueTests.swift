import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class ReceiptReadingQueueTests: XCTestCase {
    private let lunch = #"{"merchant":"Ichiran","amount":"1960","currency":"JPY","payer":"Mia"}"#
    private var store: LedgerStore!
    private var ledger: Ledger!
    private var receipt: Receipt!

    override func setUp() async throws {
        store = try LedgerStore.inMemory()
        ledger = try store.createLedger(name: "Kyoto", currency: "JPY", members: ["Zhou"], myName: "Mia").ledger
        receipt = try store.saveReceipt(ledgerId: ledger.id, pages: [ReceiptPage(original: Data([1]), image: Data([2])), ReceiptPage(original: Data([3]), image: Data([4]))])
    }

    private func reading() throws -> ReceiptReading? {
        try store.writer.read { try LedgerStore.receiptReading($0, receiptId: self.receipt.id) }
    }

    private func queue(_ read: @escaping ReceiptReadingQueue.Read) -> ReceiptReadingQueue {
        ReceiptReadingQueue(store: { [store] in store! }, read: read)
    }

    func testAReadReceiptIsStoredAsADraftWithItsPagesAndNote() async throws {
        var seen: (pages: [Data], note: String, ledgerId: EntityID)?
        let queue = queue { [lunch] pages, note, ledgerId in
            seen = (pages, note, ledgerId)
            return ReceiptReadingResult(payload: lunch, reply: "Done.")
        }
        try queue.start(receipt: receipt, note: "the beer was mine")
        XCTAssertEqual(try reading()?.status, .running)
        XCTAssertTrue(queue.isReading(receipt.id))

        await queue.finish(receipt.id)
        XCTAssertEqual(seen?.pages, [Data([2]), Data([4])])
        XCTAssertEqual(seen?.note, "the beer was mine")
        XCTAssertEqual(seen?.ledgerId, ledger.id)
        XCTAssertEqual(try reading()?.status, .ready)
        XCTAssertEqual(try reading()?.draft, lunch)
        XCTAssertFalse(queue.isReading(receipt.id))
    }

    func testAReceiptAlreadyBeingReadIsNotSentTwice() async throws {
        var calls = 0
        let queue = queue { [lunch] _, _, _ in
            calls += 1
            await Task.yield()
            return ReceiptReadingResult(payload: lunch, reply: "")
        }
        try queue.start(receipt: receipt, note: "")
        try queue.start(receipt: receipt, note: "")
        await queue.finish(receipt.id)
        XCTAssertEqual(calls, 1)
    }

    func testAReplyWithoutADraftFailsWithWhatTheModelSaid() async throws {
        let queue = queue { _, _, _ in ReceiptReadingResult(payload: nil, reply: "This is not a receipt.") }
        try queue.start(receipt: receipt, note: "")
        await queue.finish(receipt.id)
        XCTAssertEqual(try reading()?.status, .failed)
        XCTAssertEqual(try reading()?.reply, "This is not a receipt.")
        XCTAssertNil(try reading()?.error)
    }

    func testAFailureKeepsItsCodeAndTheReceiptCanBeReadAgain() async throws {
        var attempts = 0
        let queue = queue { [lunch] _, _, _ in
            attempts += 1
            if attempts == 1 { throw ReceiptReadFailure(code: "quotaExceeded") }
            return ReceiptReadingResult(payload: lunch, reply: "")
        }
        try queue.start(receipt: receipt, note: "")
        await queue.finish(receipt.id)
        XCTAssertEqual(try reading()?.error, "quotaExceeded")

        try queue.start(receipt: receipt, note: "")
        await queue.finish(receipt.id)
        XCTAssertEqual(try reading()?.status, .ready)
    }

    func testStoppingMarksTheReadingStopped() async throws {
        let queue = queue { _, _, _ in
            try await Task.sleep(for: .seconds(30))
            return ReceiptReadingResult(payload: nil, reply: "")
        }
        try queue.start(receipt: receipt, note: "")
        queue.stop(receipt.id)
        await queue.finish(receipt.id)
        XCTAssertEqual(try reading()?.status, .failed)
        XCTAssertEqual(try reading()?.error, "aborted")
    }

    func testAReceiptWithoutItsPhotoNeverStarts() throws {
        try store.forgetReceiptFiles(id: receipt.id)
        let queue = queue { _, _, _ in XCTFail("read without a photo"); return ReceiptReadingResult(payload: nil, reply: "") }
        XCTAssertThrowsError(try queue.start(receipt: receipt, note: ""))
        XCTAssertNil(try reading())
    }

    func testCloudQuotaFailuresKeepThePlanAndResetDate() throws {
        let cloud = CloudAgent(store: store)
        let ai = #"402 {"error":{"code":"AI_QUOTA_EXCEEDED","message":"Budget exhausted","details":{"plan":"pro","resetsAt":1800000000000}}}"#
        XCTAssertEqual(cloud.failure(ai), "quotaExceededPro")
        XCTAssertEqual(cloud.quota, CloudQuota(isPro: true, resetsAt: Date(timeIntervalSince1970: 1_800_000_000)))
        let image = #"402 {"error":{"code":"IMAGE_QUOTA_EXCEEDED","message":"Image quota exhausted","details":{"plan":"free","resetsAt":1800000000000}}}"#
        XCTAssertEqual(cloud.failure(image), "imageQuotaExceeded")
        XCTAssertEqual(cloud.imageQuota, CloudQuota(isPro: false, resetsAt: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    func testCloudConsentAndAvailabilityFailuresKeepTheirUserFeedback() {
        let cloud = CloudAgent(store: store)
        XCTAssertEqual(cloud.failure(#"403 {"error":{"code":"AI_CONSENT_REQUIRED","message":"Consent required"}}"#), "aiConsentRequired")
        XCTAssertEqual(cloud.failure(#"409 {"error":{"code":"AI_CONSENT_CHANGED","message":"Disclosure changed"}}"#), "aiConsentChanged")
        XCTAssertEqual(cloud.failure(#"403 {"error":{"code":"AGENT_FORBIDDEN","message":"Unavailable"}}"#), "unavailable")
        XCTAssertTrue(cloud.isUnavailable)
        XCTAssertEqual(cloud.failure("Model relay stream interrupted"), "Model relay stream interrupted")
    }

}
