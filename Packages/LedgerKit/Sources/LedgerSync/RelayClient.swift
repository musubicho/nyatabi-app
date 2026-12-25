import Foundation
import AppDiagnostics
import LedgerDomain
import LedgerPersistence
import Synchronization

public struct RelayErrorEnvelope: Decodable, Sendable {
    public struct Body: Decodable, Sendable {
        public struct Details: Decodable, Sendable {
            public let plan: String?
            public let resetsAt: Double?
            public let sha256: String?
            public let minimumVersion: String?
        }
        public let code: String
        public let message: String
        public let details: Details?
    }
    public let error: Body
}

public enum InviteKind: String, Sendable {
    case link, nearby
}

public struct RelayInvite: Hashable, Sendable, Decodable {
    public var token: String
    public var expiresAt: String
}

public struct RelayMember: Hashable, Sendable, Decodable {
    public var deviceId: EntityID
    public var joinedAt: String
    public var role: SyncLedgerRole?
}

public struct RelayAccount: Hashable, Sendable, Decodable {
    public var userId: String
    public var deviceIds: [EntityID]
    public var ledgerIds: [EntityID]
    public var cloudSync = false
    public var groupSuggestions: Bool?
    public var cloudAI = false
    public var weatherReminders = true
}

public struct BillingTransactionResult: Sendable, Equatable, Decodable {
    public var status: BillingStatus
    public var sandboxPurchaseSkipped: Bool
}

public struct BillingStatus: Sendable, Equatable, Codable {
    public enum Plan: String, Sendable, Codable { case free, pro }
    public struct Allowance: Sendable, Equatable, Codable {
        public var limit: Int
        public var used: Int
        public var remaining: Int
        public var resetsAt: Date

        public init(limit: Int, used: Int, remaining: Int, resetsAt: Date) {
            self.limit = limit
            self.used = used
            self.remaining = remaining
            self.resetsAt = resetsAt
        }

        private enum CodingKeys: String, CodingKey { case limit, used, remaining, resetsAt }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            limit = try c.decode(Int.self, forKey: .limit)
            used = try c.decode(Int.self, forKey: .used)
            remaining = try c.decode(Int.self, forKey: .remaining)
            resetsAt = try c.decode(Int64.self, forKey: .resetsAt).epochDate
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(limit, forKey: .limit)
            try c.encode(used, forKey: .used)
            try c.encode(remaining, forKey: .remaining)
            try c.encode(resetsAt.epochMilliseconds, forKey: .resetsAt)
        }
    }
    public struct Points: Sendable, Equatable, Codable {
        public var available: Int
        public var allowance: Allowance?
        public var gifted: Int
        public var purchased: Int

        public init(available: Int, allowance: Allowance?, gifted: Int, purchased: Int) {
            self.available = available
            self.allowance = allowance
            self.gifted = gifted
            self.purchased = purchased
        }
    }
    public var plan: Plan
    public var subscribed: Bool
    public var lifetime: Bool
    public var proExpiresAt: Date?
    public var resetsAt: Date?
    public var points: Points
    public var appAccountToken: UUID

    public var hasPro: Bool { lifetime || (proExpiresAt ?? .distantPast) > Date() }

    private enum CodingKeys: String, CodingKey { case plan, subscribed, lifetime, proExpiresAt, resetsAt, points, appAccountToken }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plan = try container.decode(Plan.self, forKey: .plan)
        subscribed = try container.decode(Bool.self, forKey: .subscribed)
        lifetime = try container.decode(Bool.self, forKey: .lifetime)
        proExpiresAt = try container.decodeIfPresent(Int64.self, forKey: .proExpiresAt)?.epochDate
        resetsAt = try container.decodeIfPresent(Int64.self, forKey: .resetsAt)?.epochDate
        points = try container.decode(Points.self, forKey: .points)
        appAccountToken = try container.decode(UUID.self, forKey: .appAccountToken)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(plan, forKey: .plan)
        try c.encode(subscribed, forKey: .subscribed)
        try c.encode(lifetime, forKey: .lifetime)
        try c.encodeIfPresent(proExpiresAt?.epochMilliseconds, forKey: .proExpiresAt)
        try c.encodeIfPresent(resetsAt?.epochMilliseconds, forKey: .resetsAt)
        try c.encode(points, forKey: .points)
        try c.encode(appAccountToken, forKey: .appAccountToken)
    }
}

private extension Int64 {
    var epochDate: Date { Date(timeIntervalSince1970: Double(self) / 1000) }
}

private extension Date {
    var epochMilliseconds: Int64 { Int64(timeIntervalSince1970 * 1000) }
}

public struct PlaceCity: Sendable, Decodable, Equatable {
    public var city: String
    public var countryCode: String
}

public struct GooglePlaceDetails: Sendable, Decodable, Hashable {
    public var placeId: String
    public var name: String
    public var type: String?
    public var latitude: Double
    public var longitude: Double
    public var mapsUrl: String?

    public init(placeId: String, name: String, type: String?, latitude: Double, longitude: Double, mapsUrl: String?) {
        self.placeId = placeId
        self.name = name
        self.type = type
        self.latitude = latitude
        self.longitude = longitude
        self.mapsUrl = mapsUrl
    }
}

public struct GeocodedPlaces: Sendable, Decodable {
    public struct Place: Sendable, Decodable {
        public var id: String
        public var name: String
        public var address: String
        public var latitude: Double
        public var longitude: Double
    }
    public var exact: Bool
    public var places: [Place]
}

struct CloudUsageRow: Decodable {
    var runId: String?
    var kind: String
    var input: Int
    var cacheRead: Int
    var cacheWrite: Int
    var output: Int
    var requestInput: Int
    var requestCacheRead: Int
    var requestCacheWrite: Int
    var searches: Int
    var cold: Bool
    var costMicros: Int?
    var ttftMs: Int?
    var durationMs: Int?
    var createdAt: String

    var row: UsageRow {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: createdAt) ?? ISO8601DateFormatter().date(from: createdAt) ?? .distantPast
        return UsageRow(runId: runId, kind: kind, input: input, cacheRead: cacheRead, cacheWrite: cacheWrite, output: output,
                        requestInput: requestInput, requestCacheRead: requestCacheRead, requestCacheWrite: requestCacheWrite,
                        searches: searches, cold: cold, costMicros: costMicros, ttftMs: ttftMs, durationMs: durationMs, createdAt: date)
    }
}

public struct UsageSummary: Sendable, Equatable, Decodable {
    public struct Bucket: Sendable, Equatable, Decodable {
        public var calls: Int
        public var input: Int
        public var cacheRead: Int
        public var cacheWrite: Int
        public var output: Int
        public var hitRate: Double?
        public var steadyHitRate: Double?
        public var medianHitRate: Double?
        public var searches: Int
        public var searchCalls: Int
        public var searchTokens: Int
        public var costMicros: Int
        public var ttftP50: Double?
        public var speedP50: Double?
    }
    public struct Quota: Sendable, Equatable, Decodable {
        public var plan: String
        public var spentMicros: Int
        public var budgetMicros: Int
        public var resetsAt: Int64
        public var resetsAtDate: Date { Date(timeIntervalSince1970: Double(resetsAt) / 1000) }
    }
    public var windows: [String: [String: Bucket]]
    public var quota: Quota
}

public final class RelayClient: Sendable {
    public static let tokenKey = "relayToken"
    public static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    public static let appVersionHeader = "X-Nyatabi-Version"

    public let baseURL: URL
    public let actorId: EntityID
    public let isSandbox: Bool
    public let compatibility: RelayCompatibility
    // UserDefaults is documented thread-safe but not annotated Sendable.
    nonisolated(unsafe) let defaults: UserDefaults
    let session: URLSession
    private let registration = Registration()
    private let compatibilityCheck = CompatibilityCheck()
    private let rateLimited = Mutex<(@Sendable (Duration) -> Void)?>(nil)
    private let sessionRejected = Mutex<(@Sendable (String) -> Void)?>(nil)

    public init(baseURL: URL, actorId: EntityID, defaults: UserDefaults = .standard, session: URLSession = .shared, isSandbox: Bool = false,
                compatibilityDefaults: UserDefaults? = nil) {
        self.isSandbox = isSandbox
        self.baseURL = baseURL
        self.actorId = actorId
        self.defaults = defaults
        self.session = session
        compatibility = RelayCompatibility(baseURL: baseURL, appVersion: Self.appVersion, defaults: compatibilityDefaults ?? defaults)
    }

    public func onRateLimited(_ handler: @escaping @Sendable (Duration) -> Void) {
        rateLimited.withLock { $0 = handler }
    }

    // Gets the bearer token of each 401 that wasn't sent with this device's own token, such as a lapsed account session.
    public func onSessionRejected(_ handler: @escaping @Sendable (String) -> Void) {
        sessionRejected.withLock { $0 = handler }
    }

    public func onCompatibilityChanged(_ handler: @escaping @Sendable () -> Void) {
        compatibility.onChange(handler)
    }

    public func checkCompatibility() async throws {
        try await compatibilityCheck.run { [self] in try await fetchCompatibility() }
    }

    private func fetchCompatibility() async throws {
        struct Policy: Decodable { var minimumVersion: String? }
        let revision = compatibility.revision
        do {
            let policy = try await request("GET", "client", body: nil, token: nil, as: Policy.self).value
            if let minimum = policy.minimumVersion, RelayCompatibility.components(minimum) == nil { throw RelayError.invalidResponse }
            compatibility.record(minimumVersion: policy.minimumVersion, ifUnchanged: revision)
        } catch RelayError.rejected(404, _) {
            // Servers released before the version policy still support their existing protocol.
            compatibility.record(minimumVersion: nil, ifUnchanged: revision)
        }
        if compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
    }

    public func requireServerAccess() async throws {
        if isSandbox { throw RelayError.sandbox }
        if compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
        if !compatibility.checked {
            try await compatibilityCheck.run { [self] in
                if !compatibility.checked { try await fetchCompatibility() }
            }
        }
        if compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
    }

    func requireUpgrade(minimumVersion: String? = nil) -> RelayError {
        let minimum = minimumVersion.flatMap { RelayCompatibility.components($0) == nil ? nil : $0 } ?? compatibility.minimumVersion
        compatibility.record(minimumVersion: minimum, refused: true)
        return .upgradeRequired
    }

    public var hasToken: Bool { defaults.string(forKey: Self.tokenKey) != nil }

    public func members(ledgerId: EntityID) async throws -> [RelayMember] {
        try await send("GET", "ledgers/\(ledgerId.description)/members", as: [RelayMember].self).value
    }

    public func removeMember(ledgerId: EntityID, deviceId: EntityID) async throws {
        _ = try await send("DELETE", "ledgers/\(ledgerId.description)/members/\(deviceId.description)", as: Ignored.self)
    }

    public func createInvite(ledgerId: EntityID, kind: InviteKind) async throws -> RelayInvite {
        let body = try JSONEncoder().encode(["kind": kind.rawValue])
        return try await send("POST", "ledgers/\(ledgerId.description)/invites", body: body, as: RelayInvite.self).value
    }

    public func revokeInvites(ledgerId: EntityID) async throws {
        _ = try await send("DELETE", "ledgers/\(ledgerId.description)/invites", as: Ignored.self)
    }

    public func redeem(token: String) async throws -> EntityID {
        struct Redeemed: Decodable { var ledgerId: EntityID }
        let path = "invites/\(token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? token)/redeem"
        return try await send("POST", path, as: Redeemed.self).value.ledgerId
    }

    public func signIn(appleIdToken: String, nonce: String) async throws -> String {
        struct IdToken: Encodable { var token: String; var nonce: String }
        struct SignIn: Encodable { var provider = "apple"; var idToken: IdToken }
        let body = try JSONEncoder().encode(SignIn(idToken: IdToken(token: appleIdToken, nonce: nonce)))
        let (_, response) = try await load("POST", "auth/sign-in/social", body: body, token: nil)
        guard let sessionToken = response.value(forHTTPHeaderField: "set-auth-token"), !sessionToken.isEmpty else { throw RelayError.unauthorized }
        return sessionToken
    }

    public func signIn(lobehubAccessToken: String) async throws -> String {
        let body = try JSONEncoder().encode(["accessToken": lobehubAccessToken])
        let (_, response) = try await load("POST", "auth/lobehub", body: body, token: nil)
        guard let sessionToken = response.value(forHTTPHeaderField: "set-auth-token"), !sessionToken.isEmpty else { throw RelayError.unauthorized }
        return sessionToken
    }

    public func signIn(email: String, password: String) async throws -> (token: String, userId: String) {
        struct SignedIn: Decodable {
            struct User: Decodable { var id: String }
            var user: User
        }
        let body = try JSONEncoder().encode(["email": email, "password": password])
        let (data, response) = try await load("POST", "auth/sign-in/email", body: body, token: nil)
        guard let sessionToken = response.value(forHTTPHeaderField: "set-auth-token"), !sessionToken.isEmpty else { throw RelayError.unauthorized }
        return (sessionToken, try JSONDecoder().decode(SignedIn.self, from: data).user.id)
    }

    public func bindDevice(sessionToken: String) async throws -> RelayAccount {
        let body = try JSONEncoder().encode(["deviceToken": try await token()])
        return try await request("POST", "account/devices", body: body, token: sessionToken, as: RelayAccount.self).value
    }

    public func account() async throws -> RelayAccount? {
        do {
            return try await send("GET", "account", as: RelayAccount.self).value
        } catch RelayError.rejected(404, _) {
            return nil
        }
    }

    public func setCloudSync(_ enabled: Bool) async throws -> [EntityID] {
        struct Switched: Decodable { var deletedLedgerIds: [EntityID] }
        return try await send("PUT", "account/cloud-sync", body: try JSONEncoder().encode(["enabled": enabled]), as: Switched.self).value.deletedLedgerIds
    }

    public func signOut(sessionToken: String?) async throws {
        _ = try await send("POST", "account/sign-out", as: Ignored.self)
        guard let sessionToken else { return }
        await endSession(sessionToken)
    }

    public func endSession(_ sessionToken: String) async {
        _ = try? await load("POST", "auth/sign-out", body: Data("{}".utf8), token: sessionToken)
    }

    public func billingStatus(sessionToken: String) async throws -> BillingStatus {
        try await request("GET", "billing/status", body: nil, token: sessionToken, as: BillingStatus.self).value
    }

    public func recordTransaction(sessionToken: String, signedTransaction: String) async throws -> BillingTransactionResult {
        let body = try JSONEncoder().encode(["signedTransaction": signedTransaction])
        return try await request("POST", "billing/transactions", body: body, token: sessionToken, as: BillingTransactionResult.self).value
    }

    public func deleteAccount(sessionToken: String, authorizationCode: String? = nil, lobehubRefreshToken: String? = nil) async throws -> [EntityID] {
        struct Deleted: Decodable { var soloLedgerIds: [EntityID] }
        let body = try JSONEncoder().encode(["authorizationCode": authorizationCode, "lobehubRefreshToken": lobehubRefreshToken].compactMapValues { $0 })
        return try await request("DELETE", "account", body: body, token: sessionToken, as: Deleted.self).value.soloLedgerIds
    }

    public func socketRequest() async throws -> URLRequest {
        try await requireServerAccess()
        guard var components = URLComponents(url: baseURL.appending(path: "api/sync/socket"), resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue(Self.appVersion, forHTTPHeaderField: Self.appVersionHeader)
        return request
    }

    func resetToken(ifStill failed: String) {
        if defaults.string(forKey: Self.tokenKey) == failed { defaults.removeObject(forKey: Self.tokenKey) }
    }

    public func geocode(name: String?, address: String?, area: String?) async throws -> GeocodedPlaces {
        let query = ["name": name, "address": address, "area": area].compactMapValues { $0?.isEmpty == false ? $0 : nil }
        return try await send("GET", "places/geocode", query: query, as: GeocodedPlaces.self).value
    }

    public func googlePlace(id: String, language: String) async throws -> GooglePlaceDetails {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? id
        return try await send("GET", "places/google/\(encoded)", query: ["language": language], as: GooglePlaceDetails.self).value
    }

    public func city(latitude: Double, longitude: Double) async throws -> PlaceCity? {
        let query = ["lat": String(format: "%.2f", latitude), "lon": String(format: "%.2f", longitude)]
        return try await send("GET", "places/city", query: query, as: PlaceCity?.self).value
    }

    public func conversationUsage(sessionToken: String, conversationId: String) async throws -> [UsageRow] {
        let encoded = conversationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? conversationId
        return try await request("GET", "agent/conversations/\(encoded)/usage", body: nil, token: sessionToken, as: [CloudUsageRow].self).value.map(\.row)
    }

    public func nearbySearch(sessionToken: String, body: Data) async throws -> Data {
        let (data, _) = try await load("POST", "nearby/search", body: body, token: sessionToken)
        guard let envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any], let value = envelope["data"] else { throw RelayError.missingEnvelope }
        return try JSONSerialization.data(withJSONObject: value)
    }

    public func usageSummary(sessionToken: String) async throws -> UsageSummary {
        try await request("GET", "usage/summary", body: nil, token: sessionToken, as: UsageSummary.self).value
    }

    package struct Ignored: Decodable {}
    private struct Envelope<T: Decodable>: Decodable { var data: T }

    func token() async throws -> String {
        if let token = defaults.string(forKey: Self.tokenKey) { return token }
        return try await registration.run {
            if let token = self.defaults.string(forKey: Self.tokenKey) { return token }
            struct Registered: Decodable { var token: String }
            let body = try JSONEncoder().encode(["actorId": self.actorId.description])
            do {
                let token = try await self.request("POST", "devices", body: body, token: nil, as: Registered.self).value.token
                self.defaults.set(token, forKey: Self.tokenKey)
                return token
            } catch RelayError.rejected(409, _) {
                throw RelayError.identityLost
            }
        }
    }

    func send<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil, as type: T.Type) async throws -> (value: T, status: Int) {
        let used = try await token()
        do {
            return try await request(method, path, query: query, body: body, token: used, as: type)
        } catch RelayError.unauthorized {
            resetToken(ifStill: used)
            return try await request(method, path, query: query, body: body, token: try await token(), as: type)
        }
    }

    package func request<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: Data?, token: String?, as type: T.Type) async throws -> (value: T, status: Int) {
        let (data, response) = try await load(method, path, query: query, body: body, token: token)
        if let ignored = Ignored() as? T { return (ignored, response.statusCode) }
        do { return (try JSONDecoder().decode(Envelope<T>.self, from: data).data, response.statusCode) }
        catch {
            var request = URLRequest(url: baseURL.appending(path: "api/\(path)"))
            request.httpMethod = method
            await NetworkDiagnostics.shared.record(.init("relay.decode", request: request), phase: "failed", response: response, error: error)
            throw error
        }
    }

    package func load(_ method: String, _ path: String, query: [String: String] = [:], body: Data?, token: String?, contentType: String = "application/json",
                      delegate: (any URLSessionTaskDelegate)? = nil) async throws -> (Data, HTTPURLResponse) {
        if isSandbox { throw RelayError.sandbox }
        if path != "client" { try await requireServerAccess() }
        guard var components = URLComponents(url: baseURL.appending(path: "api/\(path)"), resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if path == "client" {
            request.timeoutInterval = 5
            request.cachePolicy = .reloadIgnoringLocalCacheData
        }
        request.setValue(Self.appVersion, forHTTPHeaderField: Self.appVersionHeader)
        request.httpBody = body
        // Better Auth rejects cookie-bearing POSTs without an Origin header, and every call here authenticates with a bearer token.
        request.httpShouldHandleCookies = false
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await SyncInspector.shared.http(request) {
                try await NetworkDiagnostics.data(for: request, session: session, operation: "relay", delegate: delegate)
            }
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw error.code == .notConnectedToInternet ? RelayError.offline : RelayError.network(error.code.rawValue)
        }
        guard let http = response as? HTTPURLResponse else { throw RelayError.invalidResponse }
        if (200..<300).contains(http.statusCode) { return (data, http) }
        let refusal = try? JSONDecoder().decode(RelayErrorEnvelope.self, from: data).error
        let code = refusal?.code
        // Business 429s (LOCATE_THROTTLED, LOCATE_LIMIT_REACHED) concern one feature; only a real rate limit, or a proxy's bare 429, pauses sync.
        if http.statusCode == 429, ["RATE_LIMITED", nil].contains(code) {
            rateLimited.withLock { $0 }?(.seconds(http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 10))
        }
        switch http.statusCode {
        case 426: throw requireUpgrade(minimumVersion: refusal?.details?.minimumVersion ?? http.value(forHTTPHeaderField: "X-Nyatabi-Min-Version"))
        case 401:
            if let token, token != defaults.string(forKey: Self.tokenKey) { sessionRejected.withLock { $0 }?(token) }
            throw RelayError.unauthorized
        case 403:
            switch code {
            case "MEMBERSHIP_REMOVED": throw RelayError.membershipRemoved
            case "CLOUD_SYNC_OFF": throw RelayError.cloudSyncOff
            default: throw RelayError.forbidden
            }
        case 410: throw RelayError.gone
        case 413:
            throw code == "STORAGE_FULL" ? RelayError.rejected(413, "STORAGE_FULL") : RelayError.tooLarge
        case 400..<500: throw RelayError.rejected(http.statusCode, code ?? "")
        case let status: throw RelayError.server(status)
        }
    }
}

private actor Registration {
    private var inFlight: Task<String, Error>?

    func run(_ register: @escaping @Sendable () async throws -> String) async throws -> String {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await register() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }
}
