import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

public struct CloudAgentConfig: Decodable, Sendable {
    public var model: AgentModel
    public var memoryEnabled: Bool
}

extension RelayClient {
    public func agentConfig(sessionToken: String) async throws -> CloudAgentConfig {
        try await request("GET", "agent/config", body: nil, token: sessionToken, as: CloudAgentConfig.self).value
    }

    public func routeMemory(sessionToken: String, runId: EntityID, message: Data) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: ["runId": runId.description, "message": JSONSerialization.jsonObject(with: message)])
        return try await unwrapped("POST", "agent/memory/route", body: body, token: sessionToken)
    }

    public func routeShare(sessionToken: String, page: Data) async throws -> String? {
        let data = try await unwrapped("POST", "agent/share/route", body: page, token: sessionToken)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["intent"] as? String
    }

    public func finishTurn(sessionToken: String, turnId: EntityID, runId: EntityID, status: String, ledgerId: EntityID?, locale: String, timeZone: String,
                           memoryJob: Data?) async throws -> Data {
        var body: [String: Any] = ["runId": runId.description, "status": status, "ledgerId": ledgerId?.description ?? NSNull(), "locale": locale, "timeZone": timeZone]
        if let memoryJob { body["memoryJob"] = try JSONSerialization.jsonObject(with: memoryJob) }
        let data = try await unwrapped("POST", "agent/turns/\(turnId.description)/finish", body: try JSONSerialization.data(withJSONObject: body), token: sessionToken)
        let notices = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["notices"] ?? []
        return try JSONSerialization.data(withJSONObject: notices)
    }

    private func unwrapped(_ method: String, _ path: String, query: [String: String] = [:], body: Data?, token: String) async throws -> Data {
        let (data, _) = try await load(method, path, query: query, body: body, token: token)
        let value = (try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any])?["data"] ?? NSNull()
        return try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
    }
}
