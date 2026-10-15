import Foundation

public struct GroupAgentSettings: Hashable, Sendable, Decodable {
    public var groupSuggestions: Bool?
    public var cloudAI: Bool

    public init(groupSuggestions: Bool?, cloudAI: Bool) {
        self.groupSuggestions = groupSuggestions
        self.cloudAI = cloudAI
    }
}

extension RelayClient {
    @discardableResult
    public func setGroupAgent(suggestions: Bool?, cloudAI: Bool) async throws -> GroupAgentSettings {
        let body = try JSONSerialization.data(withJSONObject: ["suggestions": suggestions as Any? ?? NSNull(), "cloudAI": cloudAI])
        return try await send("PUT", "account/group-agent", body: body, as: GroupAgentSettings.self).value
    }
}
