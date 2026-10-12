import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

public struct CloudAgentConfig: Decodable, Sendable {
    public var model: AgentModel
    public var memoryEnabled: Bool
}

public struct CloudMemory: Decodable, Sendable, Identifiable {
    public var id: String
    public var subjectParticipantId: EntityID?
    public var ledgerId: EntityID?
    public var dimension: String
    public var feature: String
    public var resident: Bool
    public var lifetime: String
    public var source: String
    public var observations: Int
    public var expiresAt: Double?
    public var text: String
    public var evidence: String
    public var createdAt: Double
    public var writerName: String?
    public var recordedAt: Double
    public var mine: Bool
}

public struct CloudCapsule: Sendable {
    public var status: String
    public var reason: String?
    public var ops: Data
    public var generation: Int
    public var boundary: AgentExecutionBoundary?
}

public struct CloudMemoryDetail: Decodable, Sendable {
    public struct Source: Decodable, Sendable, Hashable {
        public var evidence: String
        public var at: Double
        public var scope: String?
        public var ledgerId: EntityID?
    }
    public var sources: [Source]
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

    public func memoryContext(sessionToken: String, ledgerId: EntityID?) async throws -> Data {
        try await unwrapped("GET", "agent/memory/context", query: ledgerId.map { ["ledgerId": $0.description] } ?? [:], body: nil, token: sessionToken)
    }

    public func finishTurn(sessionToken: String, turnId: EntityID, runId: EntityID, status: String, ledgerId: EntityID?, locale: String, timeZone: String,
                           memoryJob: Data?) async throws -> Data {
        var body: [String: Any] = ["runId": runId.description, "status": status, "ledgerId": ledgerId?.description ?? NSNull(), "locale": locale, "timeZone": timeZone]
        if let memoryJob { body["memoryJob"] = try JSONSerialization.jsonObject(with: memoryJob) }
        let data = try await unwrapped("POST", "agent/turns/\(turnId.description)/finish", body: try JSONSerialization.data(withJSONObject: body), token: sessionToken)
        let notices = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["notices"] ?? []
        return try JSONSerialization.data(withJSONObject: notices)
    }

    public func handOff(sessionToken: String, body: Data) async throws {
        _ = try await load("POST", "agent/capsules", body: body, token: sessionToken)
    }

    public func capsule(sessionToken: String, runId: EntityID) async throws -> CloudCapsule? {
        do {
            let data = try await unwrapped("GET", "agent/capsules/\(runId.description)", body: nil, token: sessionToken)
            return try decodeCapsule(data)
        } catch RelayError.rejected(404, _) {
            return nil
        }
    }

    public func claimCapsule(sessionToken: String, runId: EntityID, deviceId: EntityID, generation: Int) async throws -> CloudCapsule {
        let body = try JSONSerialization.data(withJSONObject: ["deviceId": deviceId.description, "generation": generation])
        return try decodeCapsule(await unwrapped("POST", "agent/capsules/\(runId.description)/claim", body: body, token: sessionToken))
    }

    private func decodeCapsule(_ data: Data) throws -> CloudCapsule {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let boundary = try (object["boundary"] as? [String: Any]).map { try JSONDecoder().decode(AgentExecutionBoundary.self, from: JSONSerialization.data(withJSONObject: $0)) }
        return CloudCapsule(status: object["status"] as? String ?? "failed", reason: object["reason"] as? String,
                            ops: try JSONSerialization.data(withJSONObject: object["ops"] ?? []), generation: object["generation"] as? Int ?? 1, boundary: boundary)
    }

    public func dropCapsule(sessionToken: String, runId: EntityID) async throws {
        do { _ = try await load("DELETE", "agent/capsules/\(runId.description)", body: nil, token: sessionToken) }
        catch RelayError.rejected(404, _) {}
    }

    private func unwrapped(_ method: String, _ path: String, query: [String: String] = [:], body: Data?, token: String) async throws -> Data {
        let (data, _) = try await load(method, path, query: query, body: body, token: token)
        let value = (try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [String: Any])?["data"] ?? NSNull()
        return try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
    }

    public func memories(sessionToken: String) async throws -> [CloudMemory] {
        try await request("GET", "agent/memories", body: nil, token: sessionToken, as: [CloudMemory].self).value
    }

    public func forgetMemory(sessionToken: String, id: String) async throws {
        _ = try await request("DELETE", "agent/memories/\(memoryPath(id))", body: nil, token: sessionToken, as: Ignored.self)
    }

    public func memoryDetail(sessionToken: String, id: String) async throws -> CloudMemoryDetail {
        try await request("GET", "agent/memories/\(memoryPath(id))", body: nil, token: sessionToken, as: CloudMemoryDetail.self).value
    }

    public func rewriteMemory(sessionToken: String, id: String, text: String) async throws {
        _ = try await request("PATCH", "agent/memories/\(memoryPath(id))", body: try JSONEncoder().encode(["text": text]), token: sessionToken, as: Ignored.self)
    }

    public func restoreMemory(sessionToken: String, id: String) async throws {
        _ = try await request("POST", "agent/memories/\(memoryPath(id))/restore", body: Data("{}".utf8), token: sessionToken, as: Ignored.self)
    }

    public func confirmMemory(sessionToken: String, id: String) async throws {
        _ = try await request("POST", "agent/memories/\(memoryPath(id))/confirm", body: Data("{}".utf8), token: sessionToken, as: Ignored.self)
    }

    private func memoryPath(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? id
    }
}
