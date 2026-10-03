import Foundation

public struct AIProcessor: Codable, Sendable, Identifiable {
    public var kind: String
    public var name: String
    public var host: String
    public var id: String { "\(kind):\(host)" }
    public init(kind: String, name: String, host: String) { self.kind = kind; self.name = name; self.host = host }
}

public struct AIConsentStatus: Decodable, Sendable {
    public var userId: String
    public var version: String
    public var processors: [AIProcessor]
    public var granted: Bool
    public var grantedAt: Double?
}

extension RelayClient {
    public func aiConsent(sessionToken: String) async throws -> AIConsentStatus {
        try await request("GET", "privacy/ai", body: nil, token: sessionToken, as: AIConsentStatus.self).value
    }

    public func grantAIConsent(sessionToken: String, version: String) async throws -> AIConsentStatus {
        try await request("PUT", "privacy/ai", body: JSONEncoder().encode(["version": version]), token: sessionToken, as: AIConsentStatus.self).value
    }

    public func revokeAIConsent(sessionToken: String) async throws -> AIConsentStatus {
        try await request("DELETE", "privacy/ai", body: nil, token: sessionToken, as: AIConsentStatus.self).value
    }
}
