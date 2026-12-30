import os
import XCTest
@testable import Nyatabi

@MainActor
final class AIPrivacyCacheTests: XCTestCase {
    func testACloudGrantIsCheckedWithTheServerOnceAndKeptAcrossLaunches() async throws {
        // On a fresh install the app's launch-time compatibility check may still be in flight, sent before
        // ConsentCountingProtocol was registered; a request now would join it and fail with its real network error.
        _ = try? await AppServices.relay.checkCompatibility()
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

    // A grant saved under one model (keyed by an older build's hash of the setup) still stands after switching model or endpoint.
    func testSwitchingTheLocalModelKeepsTheGrant() throws {
        let defaults = UserDefaults.standard
        let previousSource = defaults.object(forKey: AISource.debugKey)
        let previous = AgentSettings.load()
        let previousGrants = Keychain.read(account: "privacy.ai.grants")
        defer {
            previous.save()
            defaults.set(previousSource, forKey: AISource.debugKey)
            Keychain.write(previousGrants ?? "{}", account: "privacy.ai.grants")
        }
        defaults.set(AISource.local.rawValue, forKey: AISource.debugKey)
        AgentSettings(provider: .openai, model: "model-a", baseURL: "https://one.example/v1", apiKey: previous.apiKey).save()
        let grant = #"{"grantedAt":0,"processors":[]}"#
        Keychain.write(#"{"local:\#(AppServices.store.actorId.description):a-hash-from-an-older-build":\#(grant)}"#, account: "privacy.ai.grants")
        XCTAssertTrue(AIPrivacy.shared.isAuthorized)
        AgentSettings(provider: .openai, model: "model-b", baseURL: "https://two.example/v1", apiKey: previous.apiKey).save()
        XCTAssertTrue(AIPrivacy.shared.isAuthorized, "switching model or endpoint asked for consent again")
        Keychain.write("{}", account: "privacy.ai.grants")
        XCTAssertFalse(AIPrivacy.shared.isAuthorized)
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
