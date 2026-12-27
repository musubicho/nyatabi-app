import Foundation
import LedgerDomain

public struct GroupAgentSettings: Hashable, Sendable, Decodable {
    public var cloudAI: Bool

    public init(cloudAI: Bool) {
        self.cloudAI = cloudAI
    }
}

extension RelayAccount {
    private enum CodingKeys: String, CodingKey { case userId, deviceIds, ledgerIds, cloudSync, cloudAI, weatherReminders }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(userId: try container.decode(String.self, forKey: .userId), deviceIds: try container.decode([EntityID].self, forKey: .deviceIds),
                  ledgerIds: try container.decode([EntityID].self, forKey: .ledgerIds), cloudSync: try container.decode(Bool.self, forKey: .cloudSync),
                  cloudAI: try container.decode(Bool.self, forKey: .cloudAI),
                  weatherReminders: try container.decodeIfPresent(Bool.self, forKey: .weatherReminders) ?? true)
    }
}

extension RelayClient {
    @discardableResult
    public func setGroupAgent(cloudAI: Bool) async throws -> GroupAgentSettings {
        let body = try JSONSerialization.data(withJSONObject: ["suggestions": NSNull(), "cloudAI": cloudAI])
        return try await send("PUT", "account/group-agent", body: body, as: GroupAgentSettings.self).value
    }
}
