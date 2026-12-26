import AgentClient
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

    func testCloudQuotaFailuresKeepTheRefillDateOnlyForSubscribers() throws {
        let cloud = CloudAgent(store: store)
        let subscribed = #"402 {"error":{"code":"AI_QUOTA_EXCEEDED","message":"Not enough AI points","details":{"plan":"pro","resetsAt":1800000000000}}}"#
        XCTAssertEqual(cloud.failure(subscribed), "quotaExceededPro")
        XCTAssertEqual(cloud.quota, CloudQuota(subscribed: true, resetsAt: Date(timeIntervalSince1970: 1_800_000_000)))
        let lifetime = #"402 {"error":{"code":"AI_QUOTA_EXCEEDED","message":"Not enough AI points","details":{"plan":"pro","resetsAt":null}}}"#
        XCTAssertEqual(cloud.failure(lifetime), "quotaExceeded")
        XCTAssertEqual(cloud.quota, CloudQuota(subscribed: false, resetsAt: nil))
    }

    func testCloudConsentAndAvailabilityFailuresKeepTheirUserFeedback() {
        let cloud = CloudAgent(store: store)
        XCTAssertEqual(cloud.failure(#"403 {"error":{"code":"AI_CONSENT_REQUIRED","message":"Consent required"}}"#), "aiConsentRequired")
        XCTAssertEqual(cloud.failure(#"409 {"error":{"code":"AI_CONSENT_CHANGED","message":"Disclosure changed"}}"#), "aiConsentChanged")
        XCTAssertEqual(cloud.failure(#"403 {"error":{"code":"AGENT_FORBIDDEN","message":"Unavailable"}}"#), "unavailable")
        XCTAssertTrue(cloud.isUnavailable)
        XCTAssertEqual(cloud.failure("Model relay stream interrupted"), "Model relay stream interrupted")
    }

    // A code the reply has no words of its own for keeps the code, so the failure card can name it.
    func testCloudFailuresWithOtherCodesKeepTheCode() {
        let cloud = CloudAgent(store: store)
        XCTAssertEqual(cloud.failure(#"409 {"error":{"code":"AGENT_BUSY","message":"Too many replies are finishing on the server"}}"#), "server:AGENT_BUSY")
        XCTAssertEqual(cloud.failure(#"500 {"error":{"code":"INTERNAL_ERROR","message":"Internal server error"}}"#), "server:INTERNAL_ERROR")
    }

    func testCloudFormsCanStartWithoutChatStateWhileChatKeepsItsModel() async throws {
        let previousSession = Keychain.read(account: AccountModel.sessionKey)
        let previousUser = Keychain.read(account: AccountModel.userIdKey)
        let previousSource = UserDefaults.standard.object(forKey: AISource.debugKey)
        URLProtocol.registerClass(CloudFormProtocol.self)
        Keychain.write("cloud-form-test", account: AccountModel.sessionKey)
        UserDefaults.standard.set(AISource.cloud.rawValue, forKey: AISource.debugKey)
        defer {
            URLProtocol.unregisterClass(CloudFormProtocol.self)
            Keychain.write(previousSession ?? "", account: AccountModel.sessionKey)
            Keychain.write(previousUser ?? "", account: AccountModel.userIdKey)
            UserDefaults.standard.set(previousSource, forKey: AISource.debugKey)
        }

        let cloud = CloudAgent(store: store)
        let runId = EntityID()
        let session = try await cloud.session(runId: runId, conversationId: EntityID(), turnId: EntityID(),
                                              ports: { _, _, _ in Data("null".utf8) }, onEvent: { _ in })
        XCTAssertNil(try store.executionModel(runId: runId))
        await session.close()

        let conversation = try store.openConversation(ledgerId: ledger.id)
        let run = try store.beginAgentRun(conversationId: conversation.id, text: "Read my receipt").run
        let original = AgentModel(id: "original-model", api: .openAI, baseURL: URL(string: "https://model.invalid")!)
        try store.requireExecutionModel(runId: run.id, model: original)
        do {
            let session = try await cloud.session(runId: run.id, conversationId: conversation.id, turnId: run.userMessageId,
                                                  ports: { _, _, _ in Data("null".utf8) }, onEvent: { _ in })
            await session.close()
            XCTFail("A persisted chat must reject a changed model")
        } catch AgentError.invalidResponse(_, let message) {
            XCTAssertTrue(message.contains("model configuration changed"))
        }
    }
}

private final class CloudFormProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.path == "/api/client" || request.value(forHTTPHeaderField: "Authorization") == "Bearer cloud-form-test"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let body: Data
        switch request.url?.path {
        case "/api/client":
            body = Data(#"{"data":{"minimumVersion":null}}"#.utf8)
        case "/api/privacy/ai":
            body = Data(#"{"data":{"userId":"cloud-form-test","version":"test","processors":[],"granted":true}}"#.utf8)
        case "/api/agent/config":
            let model = AgentModel(id: "current-model", api: .openAI, baseURL: URL(string: "https://model.invalid")!)
            let encoded = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(model))
            body = try! JSONSerialization.data(withJSONObject: ["data": ["model": encoded, "memoryEnabled": false]])
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
