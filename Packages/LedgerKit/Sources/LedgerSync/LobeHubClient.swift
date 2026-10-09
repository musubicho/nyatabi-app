import Foundation
import AppDiagnostics
import LedgerPersistence

public struct LobeHubDeviceLogin: Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURL: URL
    public let interval: Int
    public let expiresAt: Date
}

public enum LobeHubPoll: Sendable, Equatable {
    case pending, slowDown, connected, denied, expired
}

public struct LobeHubAccountInfo: Sendable, Equatable {
    public let id: String?
    public let name: String?
    public let email: String?
}

public struct LobeHubModel: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let name: String
    public let contextWindow: Int
    public let maxOutput: Int
}

public enum LobeHubError: Error, Equatable, Sendable, LocalizedError {
    case signedOut
    case rejected(String)
    case noModels
    case offline

    public var errorDescription: String? {
        switch self {
        case .signedOut: String(localized: "Your LobeHub sign-in expired. Please sign in again.", bundle: .module)
        case .rejected: String(localized: "LobeHub is unavailable. Please try again later.", bundle: .module)
        case .noModels: String(localized: "LobeHub has no available models", bundle: .module)
        case .offline: String(localized: "No network connection. Connect and try again.", bundle: .module)
        }
    }
}

/// Device Flow instead of a redirect: a developer OAuth app on LobeHub is a public client without registered redirect URIs.
public actor LobeHubClient {
    public nonisolated let baseURL: URL
    private let clientId: String
    private let session: URLSession
    private let loadRefreshToken: @Sendable () -> String?
    private let saveRefreshToken: @Sendable (String?) -> Void
    private let now: @Sendable () -> Date
    private var access: (token: String, expiresAt: Date)?
    private var refreshing: Task<String, Error>?
    private var signOuts = 0

    public init(baseURL: URL = URL(string: "https://app.lobehub.com")!, clientId: String, session: URLSession = .shared, accessToken: String? = nil,
                loadRefreshToken: @escaping @Sendable () -> String?, saveRefreshToken: @escaping @Sendable (String?) -> Void,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.baseURL = baseURL
        self.clientId = clientId
        self.session = session
        self.loadRefreshToken = loadRefreshToken
        self.saveRefreshToken = saveRefreshToken
        self.now = now
        access = accessToken.map { ($0, now().addingTimeInterval(3000)) }
    }

    public nonisolated var isSignedIn: Bool { loadRefreshToken() != nil }

    public func startDeviceLogin() async throws -> LobeHubDeviceLogin {
        let body = try await post("oidc/device/auth", ["client_id": clientId, "resource": "urn:lobehub:chat", "scope": "openid profile email offline_access"])
        guard let deviceCode = body["device_code"] as? String, let userCode = body["user_code"] as? String,
              let url = ((body["verification_uri_complete"] ?? body["verification_uri"]) as? String).flatMap(URL.init(string:)) else {
            throw LobeHubError.rejected("incomplete device login")
        }
        return LobeHubDeviceLogin(deviceCode: deviceCode, userCode: userCode, verificationURL: url, interval: max(1, body["interval"] as? Int ?? 5),
                                  expiresAt: now().addingTimeInterval(TimeInterval(body["expires_in"] as? Int ?? 600)))
    }

    public func poll(_ login: LobeHubDeviceLogin) async throws -> LobeHubPoll {
        guard now() < login.expiresAt else { return .expired }
        let body = try await post("oidc/token", ["client_id": clientId, "device_code": login.deviceCode,
                                                 "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
        switch body["error"] as? String {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown
        case "access_denied": return .denied
        case "expired_token": return .expired
        case let error?: throw LobeHubError.rejected(error)
        case nil:
            try store(body)
            return .connected
        }
    }

    public func accessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let access, access.expiresAt > now().addingTimeInterval(300) { return access.token }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    public func account() async throws -> LobeHubAccountInfo {
        let discovery = try await get("/oidc/.well-known/openid-configuration", authorized: false)
        guard let endpoint = (discovery["userinfo_endpoint"] as? String).flatMap(URL.init(string:)) else { return LobeHubAccountInfo(id: nil, name: nil, email: nil) }
        let info = try await get(endpoint, authorized: true, bearer: true)
        return LobeHubAccountInfo(id: info["sub"] as? String, name: info["name"] as? String, email: info["email"] as? String)
    }

    public func models() async throws -> [LobeHubModel] {
        let body = try await get("/webapi/lobehub-model-config", authorized: true)
        return (body["models"] as? [[String: Any]] ?? []).compactMap { item in
            let abilities = item["abilities"] as? [String: Any] ?? [:]
            guard item["type"] as? String == "chat", item["enabled"] as? Bool != false, abilities["vision"] as? Bool == true,
                  abilities["functionCall"] as? Bool == true,
                  let id = item["id"] as? String else { return nil }
            return LobeHubModel(id: id, name: item["displayName"] as? String ?? id,
                                contextWindow: item["contextWindowTokens"] as? Int ?? 128_000, maxOutput: item["maxOutput"] as? Int ?? 8192)
        }
    }

    public func signOut() async {
        signOuts += 1
        refreshing?.cancel()
        let refresh = loadRefreshToken()
        saveRefreshToken(nil)
        access = nil
        guard let refresh, let discovery = try? await get("/oidc/.well-known/openid-configuration", authorized: false),
              let endpoint = (discovery["revocation_endpoint"] as? String).flatMap(URL.init(string:)) else { return }
        _ = try? await post(endpoint, ["client_id": clientId, "token": refresh, "token_type_hint": "refresh_token"])
    }

    private func refresh() async throws -> String {
        guard let refresh = loadRefreshToken() else { throw LobeHubError.signedOut }
        let generation = signOuts
        let body = try await post("oidc/token", ["client_id": clientId, "grant_type": "refresh_token", "refresh_token": refresh])
        guard generation == signOuts else { throw LobeHubError.signedOut }
        if let error = body["error"] as? String {
            guard error == "invalid_grant" else { throw LobeHubError.rejected(error) }
            saveRefreshToken(nil)
            access = nil
            throw LobeHubError.signedOut
        }
        return try store(body)
    }

    @discardableResult
    private func store(_ body: [String: Any]) throws -> String {
        guard let token = body["access_token"] as? String else { throw LobeHubError.rejected("missing access token") }
        if let refresh = body["refresh_token"] as? String { saveRefreshToken(refresh) }
        access = (token, now().addingTimeInterval(TimeInterval(body["expires_in"] as? Int ?? 3600)))
        return token
    }

    private func post(_ path: String, _ form: [String: String]) async throws -> [String: Any] {
        try await post(baseURL.appending(path: path), form)
    }

    private func post(_ url: URL, _ form: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(form.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").utf8)
        return try await load(request, acceptErrors: true)
    }

    private func get(_ path: String, authorized: Bool) async throws -> [String: Any] {
        try await get(baseURL.appending(path: path), authorized: authorized)
    }

    private func get(_ url: URL, authorized: Bool, bearer: Bool = false) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        if authorized {
            let token = try await accessToken()
            request.setValue(bearer ? "Bearer \(token)" : token, forHTTPHeaderField: bearer ? "Authorization" : "Oidc-Auth")
        }
        return try await load(request, acceptErrors: false)
    }

    private func load(_ request: URLRequest, acceptErrors: Bool) async throws -> [String: Any] {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await NetworkDiagnostics.data(for: request, session: session, operation: "lobehub")
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw NetworkFailure(code: error.code.rawValue)
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) || (acceptErrors && body["error"] != nil) { return body }
        if status == 401 { throw LobeHubError.signedOut }
        throw LobeHubError.rejected("HTTP \(status)")
    }
}
