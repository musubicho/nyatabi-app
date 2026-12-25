import os
import XCTest
@testable import Nyatabi

@MainActor
final class AIPrivacyCacheTests: XCTestCase {
    func testACloudGrantIsCheckedWithTheServerOnceAndKeptAcrossLaunches() async throws {
        let previousSession = Keychain.read(account: AccountModel.sessionKey)
        let previousUser = Keychain.read(account: AccountModel.userIdKey)
        let previousSource = UserDefaults.standard.object(forKey: AISource.debugKey)
        URLProtocol.registerClass(ConsentCountingProtocol.self)
        Keychain.write("privacy-cache-test", account: AccountModel.sessionKey)
        UserDefaults.standard.set(AISource.cloud.rawValue, forKey: AISource.debugKey)
        AIPrivacy.shared.forgetCloudGrant()
        ConsentCountingProtocol.gets.withLock { $0 = 0 }
        defer {
            AIPrivacy.shared.forgetCloudGrant()
            URLProtocol.unregisterClass(ConsentCountingProtocol.self)
            Keychain.write(previousSession ?? "", account: AccountModel.sessionKey)
            Keychain.write(previousUser ?? "", account: AccountModel.userIdKey)
            UserDefaults.standard.set(previousSource, forKey: AISource.debugKey)
        }

        try await AIPrivacy.shared.require()
        try await AIPrivacy.shared.require()
        XCTAssertEqual(ConsentCountingProtocol.gets.withLock { $0 }, 1)

        try await AIPrivacy().require()
        XCTAssertEqual(ConsentCountingProtocol.gets.withLock { $0 }, 1, "a new launch reads the stored grant")

        AIPrivacy.shared.forgetCloudGrant()
        try await AIPrivacy.shared.require()
        XCTAssertEqual(ConsentCountingProtocol.gets.withLock { $0 }, 2, "a refused reply makes the next action ask the server")
    }
}

private final class ConsentCountingProtocol: URLProtocol, @unchecked Sendable {
    static let gets = OSAllocatedUnfairLock(initialState: 0)

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.path == "/api/client" || request.value(forHTTPHeaderField: "Authorization") == "Bearer privacy-cache-test"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let body: Data
        switch request.url?.path {
        case "/api/client":
            body = Data(#"{"data":{"minimumVersion":null}}"#.utf8)
        case "/api/privacy/ai":
            Self.gets.withLock { $0 += 1 }
            body = Data(#"{"data":{"userId":"privacy-cache-test","version":"test","processors":[],"granted":true}}"#.utf8)
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
