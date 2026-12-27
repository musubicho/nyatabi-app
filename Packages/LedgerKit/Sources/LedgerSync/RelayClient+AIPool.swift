import Foundation
import LedgerDomain

public struct AIPool: Hashable, Sendable, Codable {
    public struct Setting: Hashable, Sendable, Codable {
        public var enabled: Bool
        public var monthlyCapPoints: Int

        public init(enabled: Bool, monthlyCapPoints: Int) {
            self.enabled = enabled
            self.monthlyCapPoints = monthlyCapPoints
        }
    }

    public struct Contributor: Hashable, Sendable, Codable {
        public var userId: String
        public var participantId: String?
        public var name: String?
        public var capPoints: Int
        public var usedPoints: Int

        public init(userId: String, participantId: String?, name: String?, capPoints: Int, usedPoints: Int) {
            self.userId = userId
            self.participantId = participantId
            self.name = name
            self.capPoints = capPoints
            self.usedPoints = usedPoints
        }
    }

    public struct Usage: Hashable, Sendable, Codable {
        public var userId: String
        public var participantId: String?
        public var payerUserId: String
        public var points: Int

        public init(userId: String, participantId: String?, payerUserId: String, points: Int) {
            self.userId = userId
            self.participantId = participantId
            self.payerUserId = payerUserId
            self.points = points
        }
    }

    public var mine: Setting
    public var contributors: [Contributor]
    public var usage: [Usage]
    public var month: String

    public var hasPointsLeft: Bool {
        contributors.contains { $0.usedPoints < $0.capPoints }
    }
}

extension RelayClient {
    public func aiPool(ledgerId: EntityID, sessionToken: String) async throws -> AIPool {
        try await request("GET", "ledgers/\(ledgerId.description)/ai-pool", body: nil, token: sessionToken, as: AIPool.self).value
    }

    public func setAIPool(ledgerId: EntityID, _ setting: AIPool.Setting, sessionToken: String) async throws -> AIPool {
        try await request("PUT", "ledgers/\(ledgerId.description)/ai-pool", body: JSONEncoder().encode(setting), token: sessionToken, as: AIPool.self).value
    }
}
