import Foundation
import LedgerDomain

public struct GroupAgentSettings: Hashable, Sendable, Decodable {
    public var groupSuggestions: Bool?
    public var cloudAI: Bool

    public init(groupSuggestions: Bool?, cloudAI: Bool) {
        self.groupSuggestions = groupSuggestions
        self.cloudAI = cloudAI
    }

    private enum CodingKeys: String, CodingKey { case groupSuggestions, cloudAI }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        groupSuggestions = try container.decode(Bool?.self, forKey: .groupSuggestions)
        cloudAI = try container.decode(Bool.self, forKey: .cloudAI)
    }
}

extension RelayAccount {
    private enum CodingKeys: String, CodingKey { case userId, deviceIds, ledgerIds, cloudSync, groupSuggestions, cloudAI, weatherReminders }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(userId: try container.decode(String.self, forKey: .userId), deviceIds: try container.decode([EntityID].self, forKey: .deviceIds),
                  ledgerIds: try container.decode([EntityID].self, forKey: .ledgerIds), cloudSync: try container.decode(Bool.self, forKey: .cloudSync),
                  groupSuggestions: try container.decode(Bool?.self, forKey: .groupSuggestions), cloudAI: try container.decode(Bool.self, forKey: .cloudAI),
                  weatherReminders: try container.decodeIfPresent(Bool.self, forKey: .weatherReminders) ?? true)
    }
}

extension RelayClient {
    @discardableResult
    public func setGroupAgent(suggestions: Bool?, cloudAI: Bool) async throws -> GroupAgentSettings {
        let body = try JSONSerialization.data(withJSONObject: ["suggestions": suggestions as Any? ?? NSNull(), "cloudAI": cloudAI])
        return try await send("PUT", "account/group-agent", body: body, as: GroupAgentSettings.self).value
    }
}
