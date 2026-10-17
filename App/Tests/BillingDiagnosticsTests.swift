import Foundation
import LedgerPersistence
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class BillingDiagnosticsTests: XCTestCase {
    func testRefreshCoalescesAndKeepsCachedStatusOnFailure() async throws {
        let previousSession = Keychain.read(account: AccountModel.sessionKey)
        let previousStatus = UserDefaults.standard.data(forKey: "billing.status")
        let previousDate = UserDefaults.standard.object(forKey: "billing.updatedAt")
        URLProtocol.registerClass(BillingDiagnosticProtocol.self)
        BillingDiagnosticProtocol.reset()
        Keychain.write("diagnostic-test", account: AccountModel.sessionKey)
        UserDefaults.standard.removeObject(forKey: "billing.status")
        defer {
            URLProtocol.unregisterClass(BillingDiagnosticProtocol.self)
            if let previousSession { Keychain.write(previousSession, account: AccountModel.sessionKey) }
            else { Keychain.write("", account: AccountModel.sessionKey) }
            UserDefaults.standard.set(previousStatus, forKey: "billing.status")
            UserDefaults.standard.set(previousDate, forKey: "billing.updatedAt")
        }
        let model = BillingModel()
        let first = Task { await model.refresh() }
        let second = Task { await model.refresh() }
        await first.value
        await second.value
        XCTAssertEqual(BillingDiagnosticProtocol.count, 1)
        let cached = try XCTUnwrap(model.status)
        let updated = try XCTUnwrap(model.lastUpdated)
        XCTAssertFalse(model.refreshFailed)
        XCTAssertFalse(model.refreshing)

        BillingDiagnosticProtocol.fail(.timedOut)
        await model.refresh()
        XCTAssertEqual(model.status, cached)
        XCTAssertEqual(model.lastUpdated, updated)
        XCTAssertTrue(model.refreshFailed)
        XCTAssertEqual(model.message, NetworkFailure.message(URLError(.timedOut)))

        BillingDiagnosticProtocol.fail(nil)
        await model.refresh()
        XCTAssertFalse(model.refreshFailed)
        XCTAssertNil(model.message)
    }
}

private final class BillingDiagnosticProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var failure: URLError.Code?
    nonisolated(unsafe) private static var requests = 0
    static var count: Int { lock.withLock { requests } }
    static func reset() { lock.withLock { requests = 0; failure = nil } }
    static func fail(_ code: URLError.Code?) { lock.withLock { failure = code } }

    override class func canInit(with request: URLRequest) -> Bool { ["/api/client", "/api/billing/status"].contains(request.url?.path ?? "") }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let policy = request.url?.path == "/api/client"
        let error = Self.lock.withLock { Self.requests += policy ? 0 : 1; return policy ? nil : Self.failure }
        if let error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        let body = policy ? #"{"data":{"minimumVersion":null}}"# : #"{"data":{"plan":"free","subscribed":false,"lifetime":false,"resetsAt":null,"appAccountToken":"7a1f3c2e-0000-4000-8000-000000000000","points":{"available":100,"allowance":null,"gifted":100,"purchased":0}}}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
