import Foundation
import AppDiagnostics
import LedgerDomain
import LedgerPersistence

public enum RelayError: Error, Equatable, Sendable, LocalizedError {
    case network(Int)
    case offline
    case unauthorized
    case identityLost
    case forbidden
    case membershipRemoved
    case cloudSyncOff
    case gone
    case tooLarge
    case rejected(Int, String)
    case server(Int)
    case sandbox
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
}

public struct RelayAccount: Hashable, Sendable, Decodable {
    public var userId: String
    public var deviceIds: [EntityID]
    public var ledgerIds: [EntityID]
    public var cloudSync = false
}

public struct BillingTransactionResult: Sendable, Equatable, Decodable {
    public var status: BillingStatus
    public var sandboxPurchaseSkipped: Bool
}

public struct BillingStatus: Sendable, Equatable, Codable {
    public enum Plan: String, Sendable, Codable { case free, pro }
    public struct Storage: Sendable, Equatable, Codable {
        public var used: Int64
        public var limit: Int64
    }
    public struct Images: Sendable, Equatable, Codable {
        public var limit: Int
        public var used: Int
        public var remaining: Int
        public var resetsAt: Date

        private enum CodingKeys: String, CodingKey { case limit, used, remaining, resetsAt }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            limit = try c.decode(Int.self, forKey: .limit)
            used = try c.decode(Int.self, forKey: .used)
            remaining = try c.decode(Int.self, forKey: .remaining)
            resetsAt = Date(timeIntervalSince1970: Double(try c.decode(Int64.self, forKey: .resetsAt)) / 1000)
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(limit, forKey: .limit)
            try c.encode(used, forKey: .used)
            try c.encode(remaining, forKey: .remaining)
            try c.encode(Int64(resetsAt.timeIntervalSince1970 * 1000), forKey: .resetsAt)
        }
    }
    public var plan: Plan
    public var percentUsed: Int
    public var memoryPercentUsed: Int
    public var resetsAt: Date
    public var appAccountToken: UUID
    public var proExpiresAt: Date?
    public var images: Images
    public var imageCredits: Int
    public var chatCredits: Int
    public var chatDebt: Int
    public var storage: Storage?

    private enum CodingKeys: String, CodingKey { case plan, percentUsed, memoryPercentUsed, resetsAt, appAccountToken, proExpiresAt, images, imageCredits, chatCredits, chatDebt, storage }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        plan = try container.decode(Plan.self, forKey: .plan)
        percentUsed = try container.decode(Int.self, forKey: .percentUsed)
        memoryPercentUsed = try container.decodeIfPresent(Int.self, forKey: .memoryPercentUsed) ?? 0
        resetsAt = Date(timeIntervalSince1970: Double(try container.decode(Int64.self, forKey: .resetsAt)) / 1000)
        appAccountToken = try container.decode(UUID.self, forKey: .appAccountToken)
        proExpiresAt = try container.decodeIfPresent(Int64.self, forKey: .proExpiresAt).map { Date(timeIntervalSince1970: Double($0) / 1000) }
        images = try container.decode(Images.self, forKey: .images)
        imageCredits = try container.decode(Int.self, forKey: .imageCredits)
        chatCredits = try container.decode(Int.self, forKey: .chatCredits)
        chatDebt = try container.decode(Int.self, forKey: .chatDebt)
        storage = try container.decodeIfPresent(Storage.self, forKey: .storage)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(plan, forKey: .plan)
        try c.encode(percentUsed, forKey: .percentUsed)
        try c.encode(memoryPercentUsed, forKey: .memoryPercentUsed)
        try c.encode(Int64(resetsAt.timeIntervalSince1970 * 1000), forKey: .resetsAt)
        try c.encode(appAccountToken, forKey: .appAccountToken)
        try c.encodeIfPresent(proExpiresAt.map { Int64($0.timeIntervalSince1970 * 1000) }, forKey: .proExpiresAt)
        try c.encode(images, forKey: .images)
        try c.encode(imageCredits, forKey: .imageCredits)
        try c.encode(chatCredits, forKey: .chatCredits)
        try c.encode(chatDebt, forKey: .chatDebt)
        try c.encodeIfPresent(storage, forKey: .storage)
    }
}

public struct PlaceCity: Sendable, Decodable, Equatable {
    public var city: String
    public var countryCode: String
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

public struct PullPage: Sendable, Decodable {
    public var actions: [SyncAction]
    public var lastSeq: Int64
    public var hasMore: Bool
}

public final class RelayClient: Sendable {
    public static let tokenKey = "relayToken"

    public let baseURL: URL
    public let actorId: EntityID
    public let isSandbox: Bool
    // UserDefaults is documented thread-safe but not annotated Sendable.
    nonisolated(unsafe) let defaults: UserDefaults
    let session: URLSession
    private let registration = Registration()
    public let rateLimits: AsyncStream<Duration>
    private let rateLimitContinuation: AsyncStream<Duration>.Continuation

    public init(baseURL: URL, actorId: EntityID, defaults: UserDefaults = .standard, session: URLSession = .shared, isSandbox: Bool = false) {
        self.isSandbox = isSandbox
        self.baseURL = baseURL
        self.actorId = actorId
        self.defaults = defaults
        self.session = session
        (rateLimits, rateLimitContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    public var hasToken: Bool { defaults.string(forKey: Self.tokenKey) != nil }

    @discardableResult
    public func ensureLedger(_ ledgerId: EntityID, shared: Bool = false) async throws -> (generation: String, shared: Bool) {
        struct Registered: Decodable { var generation: String; var shared: Bool }
        let registered = try await send("PUT", "ledgers/\(ledgerId.description)", query: shared ? ["shared": "true"] : [:], as: Registered.self).value
        return (registered.generation, registered.shared)
    }

    public func push(ledgerId: EntityID, actions: [SyncAction]) async throws -> [(id: String, seq: Int64)] {
        struct Accepted: Decodable { var accepted: [Item] }
        struct Item: Decodable { var id: String; var seq: Int64 }
        let items = try actions.map { action -> String in
            let head = String(decoding: try JSONEncoder().encode(["id": action.id, "entity": action.entity.rawValue, "entityId": action.entityId.description]), as: UTF8.self)
            return head.dropLast() + #","payload":"# + action.payload + "}"
        }
        let body = Data(#"{"actions":["#.utf8) + Data(items.joined(separator: ",").utf8) + Data("]}".utf8)
        let restoring = actions.contains { $0.actorId != actorId }
        return try await send("POST", "ledgers/\(ledgerId.description)/actions\(restoring ? "/restore" : "")", body: body, as: Accepted.self).value.accepted.map { ($0.id, $0.seq) }
    }

    public func pull(ledgerId: EntityID, after: Int64, limit: Int) async throws -> PullPage {
        try await send("GET", "ledgers/\(ledgerId.description)/actions", query: ["after": "\(after)", "limit": "\(limit)"], as: PullPage.self).value
    }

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
        try await request("GET", "billing/status", query: ["timeZone": TimeZone.current.identifier], body: nil, token: sessionToken, as: BillingStatus.self).value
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

    public func eventsRequest() async throws -> URLRequest {
        if isSandbox { throw RelayError.sandbox }
        var request = URLRequest(url: baseURL.appending(path: "api/sync/events"))
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 3600
        return request
    }

    public func socketRequest() async throws -> URLRequest {
        if isSandbox { throw RelayError.sandbox }
        var components = URLComponents(url: baseURL.appending(path: "api/sync/socket"), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        return request
    }

    func resetToken(ifStill failed: String) {
        if defaults.string(forKey: Self.tokenKey) == failed { defaults.removeObject(forKey: Self.tokenKey) }
    }

    public func geocode(name: String?, address: String?, area: String?) async throws -> GeocodedPlaces {
        let query = ["name": name, "address": address, "area": area].compactMapValues { $0?.isEmpty == false ? $0 : nil }
        return try await send("GET", "places/geocode", query: query, as: GeocodedPlaces.self).value
    }

    public func city(latitude: Double, longitude: Double) async throws -> PlaceCity? {
        let query = ["lat": String(format: "%.2f", latitude), "lon": String(format: "%.2f", longitude)]
        return try await send("GET", "places/city", query: query, as: PlaceCity?.self).value
    }

    public func conversationUsage(sessionToken: String, conversationId: String) async throws -> [UsageRow] {
        let encoded = conversationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? conversationId
        return try await request("GET", "agent/conversations/\(encoded)/usage", body: nil, token: sessionToken, as: [CloudUsageRow].self).value.map(\.row)
    }

    public func usageSummary(sessionToken: String) async throws -> UsageSummary {
        try await request("GET", "usage/summary", body: nil, token: sessionToken, as: UsageSummary.self).value
    }

    struct Ignored: Decodable {}
    private struct Envelope<T: Decodable>: Decodable { var data: T }
    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable { var code: String; var message: String }
        var error: Body
    }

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

    func request<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: Data?, token: String?, as type: T.Type) async throws -> (value: T, status: Int) {
        let (data, response) = try await load(method, path, query: query, body: body, token: token)
        if T.self == Ignored.self { return (Ignored() as! T, response.statusCode) }
        do { return (try JSONDecoder().decode(Envelope<T>.self, from: data).data, response.statusCode) }
        catch {
            var request = URLRequest(url: baseURL.appending(path: "api/\(path)"))
            request.httpMethod = method
            await NetworkDiagnostics.shared.record(.init("relay.decode", request: request), phase: "failed", response: response, error: error)
            throw error
        }
    }

    func load(_ method: String, _ path: String, query: [String: String] = [:], body: Data?, token: String?, contentType: String = "application/json") async throws -> (Data, HTTPURLResponse) {
        if isSandbox { throw RelayError.sandbox }
        var components = URLComponents(url: baseURL.appending(path: "api/\(path)"), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.httpBody = body
        // Better Auth rejects cookie-bearing POSTs without an Origin header, and every call here authenticates with a bearer token.
        request.httpShouldHandleCookies = false
        if body != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await NetworkDiagnostics.data(for: request, session: session, operation: "relay")
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw error.code == .notConnectedToInternet ? RelayError.offline : RelayError.network(error.code.rawValue)
        }
        guard let http = response as? HTTPURLResponse else { throw RelayError.server(0) }
        if http.statusCode == 429 { rateLimitContinuation.yield(.seconds(http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 10)) }
        switch http.statusCode {
        case 200..<300: return (data, http)
        case 401: throw RelayError.unauthorized
        case 403:
            let code = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error.code
            switch code {
            case "MEMBERSHIP_REMOVED": throw RelayError.membershipRemoved
            case "CLOUD_SYNC_OFF": throw RelayError.cloudSyncOff
            default: throw RelayError.forbidden
            }
        case 410: throw RelayError.gone
        case 413: throw RelayError.tooLarge
        case 400..<500: throw RelayError.rejected(http.statusCode, (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error.code ?? "")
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
