import Foundation
import LedgerDomain
import LedgerPersistence

public struct CloudMessagePage: Decodable, Sendable {
    public var messages: [CloudMessage]
    public var activeRunId: EntityID?
    public var cursor: Double?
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

public struct CloudMemoryDetail: Decodable, Sendable {
    public struct Source: Decodable, Sendable, Hashable {
        public var evidence: String
        public var at: Double
        public var scope: String?
        public var ledgerId: EntityID?
    }
    public var sources: [Source]
}

public struct CloudImportResult: Decodable, Sendable {
    public struct Skipped: Decodable, Sendable {
        public var conversationId: EntityID
        public var reason: String
    }
    public var imported: [EntityID]
    public var skipped: [Skipped]
}

extension RelayClient {
    public func openConversation(sessionToken: String, scope: ConversationScope, id: EntityID) async throws -> CloudConversation {
        var body = ["scope": "home", "id": id.description]
        if case .ledger(let ledgerId) = scope { body = ["scope": "ledger", "ledgerId": ledgerId.description, "id": id.description] }
        return try await request("POST", "agent/conversations", body: try JSONEncoder().encode(body), token: sessionToken, as: CloudConversation.self).value
    }

    public func conversations(sessionToken: String) async throws -> [CloudConversation] {
        try await request("GET", "agent/conversations", body: nil, token: sessionToken, as: [CloudConversation].self).value
    }

    public func messages(sessionToken: String, conversationId: EntityID, after: Double?) async throws -> CloudMessagePage {
        let query = after.map { ["after": String(Int64($0))] } ?? [:]
        return try await request("GET", "agent/conversations/\(conversationId.description)/messages", query: query, body: nil, token: sessionToken,
                                 as: CloudMessagePage.self).value
    }

    public func image(sessionToken: String, id: EntityID) async throws -> Data {
        try await load("GET", "agent/images/\(id.description)", body: nil, token: sessionToken).0
    }

    public func downloadImage(_ id: EntityID, into store: LedgerStore, sessionToken: String) async throws -> Data {
        let data = try await image(sessionToken: sessionToken, id: id)
        try store.saveDownloadedImage(id: id, data: data)
        return data
    }

    public func deleteImages(sessionToken: String, ids: [EntityID]) async throws -> [EntityID] {
        struct Deleted: Decodable { var deleted: [EntityID] }
        let body = try JSONEncoder().encode(["ids": ids.map(\.description)])
        return try await request("DELETE", "agent/images", body: body, token: sessionToken, as: Deleted.self).value.deleted
    }

    public func acceptCard(sessionToken: String, messageId: EntityID, expenseId: EntityID?, ledgerId: EntityID?, planId: EntityID? = nil) async throws {
        var body: [String: String] = [:]
        body["expenseId"] = expenseId?.description
        body["ledgerId"] = ledgerId?.description
        body["planId"] = planId?.description
        _ = try await request("POST", "agent/cards/\(messageId.description)/accept", body: try JSONEncoder().encode(body), token: sessionToken, as: Ignored.self)
    }

    public func recordReceipt(sessionToken: String, receiptId: EntityID, expenseId: EntityID) async throws {
        _ = try await request("POST", "agent/receipts/\(receiptId.description)/recorded", body: try JSONEncoder().encode(["expenseId": expenseId.description]),
                              token: sessionToken, as: Ignored.self)
    }

    public func dismissCard(sessionToken: String, messageId: EntityID) async throws {
        _ = try await request("POST", "agent/cards/\(messageId.description)/dismiss", body: Data("{}".utf8), token: sessionToken, as: Ignored.self)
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

    public func importHistory(sessionToken: String, conversations: [CloudImportConversation]) async throws -> CloudImportResult {
        struct Body: Encodable { var conversations: [CloudImportConversation] }
        let body = try JSONEncoder().encode(Body(conversations: conversations))
        return try await request("POST", "agent/import", body: body, token: sessionToken, as: CloudImportResult.self).value
    }

    public func agentSocketRequest(sessionToken: String) throws -> URLRequest {
        if isSandbox { throw RelayError.sandbox }
        var components = URLComponents(url: baseURL.appending(path: "api/agent/ws"), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        return request
    }
}

extension RelayClient {
    /// True only when nothing is left to retry: a ledger the server does not know yet is tried again after the next account sync.
    public func importLocalHistory(sessionToken: String, store: LedgerStore) async throws -> Bool {
        var done = true
        for conversation in try store.cloudImportConversations() {
            if try await importConversation(sessionToken: sessionToken, conversation) == "notMember" { done = false }
        }
        return done
    }

    private func importConversation(sessionToken: String, _ conversation: CloudImportConversation) async throws -> String? {
        var bare = conversation
        bare.transcript = []
        do {
            let reason = try await importHistory(sessionToken: sessionToken, conversations: [conversation]).skipped.first?.reason
            guard reason == "invalid", !conversation.transcript.isEmpty else { return reason }
        } catch RelayError.rejected, RelayError.tooLarge {
            guard !conversation.transcript.isEmpty else { return "invalid" }
        }
        do {
            return try await importHistory(sessionToken: sessionToken, conversations: [bare]).skipped.first?.reason
        } catch RelayError.rejected, RelayError.tooLarge {
            return "invalid"
        }
    }
}
