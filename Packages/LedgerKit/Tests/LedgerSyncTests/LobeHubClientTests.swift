import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

final class FakeLobeHub: @unchecked Sendable {
    private let lock = NSLock()
    let host = "lobehub-\(EntityID().description).test"
    var baseURL: URL { URL(string: "https://\(host)")! }
    var polls: [String] = ["authorization_pending", "slow_down"]
    var accessTokens = ["access-1", "access-2", "access-3"]
    var expiresIn = 3600
    var refreshError: String?
    var tokenDelay: TimeInterval = 0
    var requests: [(path: String, form: [String: String], headers: [String: String])] = []

    private static let registry = NSLock()
    nonisolated(unsafe) private static var servers: [String: FakeLobeHub] = [:]

    init() { Self.registry.withLock { Self.servers[host] = self } }

    static func server(for request: URLRequest) -> FakeLobeHub? {
        registry.withLock { request.url?.host.flatMap { servers[$0] } }
    }

    var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeLobeHubProtocol.self]
        return URLSession(configuration: configuration)
    }

    func withState<T>(_ body: (FakeLobeHub) -> T) -> T { lock.withLock { body(self) } }

    func handle(_ request: URLRequest, body: Data) -> (Int, Any) {
        lock.withLock {
            let form = Dictionary(uniqueKeysWithValues: String(decoding: body, as: UTF8.self).split(separator: "&").compactMap { pair -> (String, String)? in
                let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                return parts.count == 2 ? (parts[0], parts[1]) : nil
            })
            requests.append((request.url!.path, form, request.allHTTPHeaderFields ?? [:]))
            switch request.url!.path {
            case "/.well-known/openid-configuration":
                return (200, ["userinfo_endpoint": "\(baseURL)/oidc/me", "revocation_endpoint": "\(baseURL)/oidc/token/revocation"])
            case "/oidc/device/auth":
                return (200, ["device_code": "device-1", "user_code": "ABCD-1234", "verification_uri": "\(baseURL)/oidc/device",
                              "verification_uri_complete": "\(baseURL)/oidc/device?user_code=ABCD-1234", "interval": 1, "expires_in": 600])
            case "/oidc/token":
                if form["grant_type"] == "refresh_token", let refreshError { return (400, ["error": refreshError]) }
                if form["grant_type"] == "urn:ietf:params:oauth:grant-type:device_code", !polls.isEmpty { return (400, ["error": polls.removeFirst()]) }
                let access = accessTokens.removeFirst()
                return (200, ["access_token": access, "refresh_token": "refresh-\(access)", "expires_in": expiresIn, "token_type": "Bearer"])
            case "/oidc/me":
                return (200, ["name": "innei", "email": "user@example.com"])
            case "/oidc/token/revocation":
                return (200, [:] as [String: String])
            case "/webapi/lobehub-model-config":
                return (200, ["models": [
                    ["id": "deepseek-v4-flash", "displayName": "DeepSeek V4 Flash", "type": "chat", "enabled": true,
                     "abilities": ["vision": true, "functionCall": true], "contextWindowTokens": 128_000, "maxOutput": 8192],
                    ["id": "text-only", "displayName": "Text Only", "type": "chat", "enabled": true, "abilities": ["functionCall": true]],
                    ["id": "gpt-image", "type": "image", "enabled": true],
                    ["id": "nano-banana", "type": "chat", "enabled": true, "abilities": ["vision": true, "functionCall": false]],
                ]])
            default:
                return (404, ["error": "not_found"])
            }
        }
    }
}

final class FakeLobeHubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { FakeLobeHub.server(for: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 65536)
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: 65536)
                if read <= 0 { break }
                body.append(buffer, count: read)
            }
            buffer.deallocate()
            stream.close()
        }
        let server = FakeLobeHub.server(for: request)!
        if request.url!.path == "/oidc/token" { Thread.sleep(forTimeInterval: server.withState { $0.tokenDelay }) }
        let (status, json) = server.handle(request, body: body)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class MemoryTokenStore: @unchecked Sendable {
    var refreshToken: String?
}

private func makeClient(_ server: FakeLobeHub, store: MemoryTokenStore = MemoryTokenStore(), now: @escaping @Sendable () -> Date = { Date() }) -> LobeHubClient {
    LobeHubClient(baseURL: server.baseURL, clientId: "lca_test", session: server.session,
                  loadRefreshToken: { store.refreshToken }, saveRefreshToken: { store.refreshToken = $0 }, now: now)
}

@Test func deviceLoginPollsThroughPendingAndSlowDownThenStoresTheTokens() async throws {
    let server = FakeLobeHub()
    let store = MemoryTokenStore()
    let client = makeClient(server, store: store)
    let login = try await client.startDeviceLogin()
    #expect(login.userCode == "ABCD-1234" && login.verificationURL.absoluteString.hasSuffix("user_code=ABCD-1234") && login.interval == 1)
    #expect(try await client.poll(login) == .pending)
    #expect(try await client.poll(login) == .slowDown)
    #expect(try await client.poll(login) == .connected)
    #expect(store.refreshToken == "refresh-access-1")
    #expect(try await client.accessToken() == "access-1")
    let auth = server.withState { $0.requests.first { $0.path == "/oidc/device/auth" }?.form }
    #expect(auth?["client_id"] == "lca_test" && auth?["resource"] == "urn:lobehub:chat" && auth?["scope"] == "openid profile email offline_access")
}

@Test func anExpiringAccessTokenIsRefreshedAndTheRotatedRefreshTokenKept() async throws {
    let server = FakeLobeHub()
    server.withState { $0.polls = []; $0.expiresIn = 60 }
    let store = MemoryTokenStore()
    let client = makeClient(server, store: store)
    #expect(try await client.poll(try await client.startDeviceLogin()) == .connected)
    #expect(try await client.accessToken() == "access-2")
    #expect(store.refreshToken == "refresh-access-2")
    let refresh = server.withState { $0.requests.last { $0.path == "/oidc/token" }?.form }
    #expect(refresh?["grant_type"] == "refresh_token" && refresh?["refresh_token"] == "refresh-access-1")
}

@Test func aRejectedRefreshSignsOut() async throws {
    let server = FakeLobeHub()
    server.withState { $0.refreshError = "invalid_grant" }
    let store = MemoryTokenStore()
    store.refreshToken = "stale"
    let client = makeClient(server, store: store)
    await #expect(throws: LobeHubError.signedOut) { try await client.accessToken() }
    #expect(store.refreshToken == nil)
    #expect(!client.isSignedIn)
}

@Test func accountAndModelsComeFromUserinfoAndTheModelConfig() async throws {
    let server = FakeLobeHub()
    server.withState { $0.polls = [] }
    let client = makeClient(server)
    #expect(try await client.poll(try await client.startDeviceLogin()) == .connected)
    let account = try await client.account()
    #expect(account.name == "innei" && account.email == "user@example.com")
    let models = try await client.models()
    #expect(models.map(\.id) == ["deepseek-v4-flash"])
    #expect(models[0].name == "DeepSeek V4 Flash" && models[0].contextWindow == 128_000 && models[0].maxOutput == 8192)
    #expect(server.withState { $0.requests.last?.headers["Oidc-Auth"] } == "access-1")
    await client.signOut()
    #expect(!client.isSignedIn)
    #expect(server.withState { $0.requests.last?.path } == "/oidc/token/revocation")
}

@Test func aTemporaryTokenEndpointErrorKeepsTheLogin() async throws {
    let server = FakeLobeHub()
    server.withState { $0.refreshError = "temporarily_unavailable" }
    let store = MemoryTokenStore()
    store.refreshToken = "kept"
    let client = makeClient(server, store: store)
    await #expect(throws: LobeHubError.rejected("temporarily_unavailable")) { try await client.accessToken() }
    #expect(store.refreshToken == "kept")
}

@Test func signingOutDuringARefreshStaysSignedOut() async throws {
    let server = FakeLobeHub()
    server.withState { $0.tokenDelay = 0.3 }
    let store = MemoryTokenStore()
    store.refreshToken = "old"
    let client = makeClient(server, store: store)
    let refreshing = Task { try? await client.accessToken() }
    try await Task.sleep(for: .milliseconds(100))
    await client.signOut()
    _ = await refreshing.value
    #expect(store.refreshToken == nil)
    #expect(!client.isSignedIn)
}
