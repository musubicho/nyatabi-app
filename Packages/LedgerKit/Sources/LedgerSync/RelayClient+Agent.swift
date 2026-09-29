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
    public var ledgerId: EntityID?
    public var key: String
    public var text: String
    public var createdAt: Double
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

    public func acceptCard(sessionToken: String, messageId: EntityID, expenseId: EntityID?, ledgerId: EntityID?) async throws {
        var body: [String: String] = [:]
        body["expenseId"] = expenseId?.description
        body["ledgerId"] = ledgerId?.description
        _ = try await request("POST", "agent/cards/\(messageId.description)/accept", body: try JSONEncoder().encode(body), token: sessionToken, as: Ignored.self)
    }

    public func dismissCard(sessionToken: String, messageId: EntityID) async throws {
        _ = try await request("POST", "agent/cards/\(messageId.description)/dismiss", body: Data("{}".utf8), token: sessionToken, as: Ignored.self)
    }

    public func memories(sessionToken: String) async throws -> [CloudMemory] {
        try await request("GET", "agent/memories", body: nil, token: sessionToken, as: [CloudMemory].self).value
    }

    public func forgetMemory(sessionToken: String, id: String) async throws {
        let path = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? id
        _ = try await request("DELETE", "agent/memories/\(path)", body: nil, token: sessionToken, as: Ignored.self)
    }

    public func importHistory(sessionToken: String, conversations: [CloudImportConversation], memories: [CloudImportMemory]) async throws -> CloudImportResult {
        struct Body: Encodable { var conversations: [CloudImportConversation]; var memories: [CloudImportMemory] }
        let body = try JSONEncoder().encode(Body(conversations: conversations, memories: memories))
        return try await request("POST", "agent/import", body: body, token: sessionToken, as: CloudImportResult.self).value
    }

    public func agentSocketRequest(sessionToken: String) -> URLRequest {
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
        do {
            _ = try await importHistory(sessionToken: sessionToken, conversations: [], memories: try store.cloudImportMemories())
        } catch RelayError.rejected, RelayError.tooLarge {}
        return done
    }

    private func importConversation(sessionToken: String, _ conversation: CloudImportConversation) async throws -> String? {
        var bare = conversation
        bare.transcript = []
        do {
            let reason = try await importHistory(sessionToken: sessionToken, conversations: [conversation], memories: []).skipped.first?.reason
            guard reason == "invalid", !conversation.transcript.isEmpty else { return reason }
        } catch RelayError.rejected, RelayError.tooLarge {
            guard !conversation.transcript.isEmpty else { return "invalid" }
        }
        do {
            return try await importHistory(sessionToken: sessionToken, conversations: [bare], memories: []).skipped.first?.reason
        } catch RelayError.rejected, RelayError.tooLarge {
            return "invalid"
        }
    }
}
