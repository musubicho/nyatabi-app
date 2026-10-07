import Foundation
import LedgerDomain
import LedgerPersistence

public struct ChatPage: Sendable {
    public var events: [ChatIncoming]
    public var hasMore: Bool
}

extension RelayClient {
    public func claimChat(conversation: String, turnId: EntityID) async throws {
        let body = try JSONEncoder().encode(["conversation": conversation, "turnId": turnId.description])
        _ = try await load("POST", "chat/claims", body: body, token: try await token())
    }

    public func publishChat(_ upload: ChatTurnUpload, to device: EntityID? = nil) async throws -> Int64 {
        var fields: [String: Any] = ["conversation": upload.conversation, "turnId": upload.turnId.description, "payload": try JSONSerialization.jsonObject(with: upload.payload)]
        if let device { fields["toDevice"] = device.description }
        let body = try JSONSerialization.data(withJSONObject: fields)
        struct Published: Decodable { var seq: Int64 }
        return try await request("POST", "chat/events", body: body, token: try await token(), as: Published.self).value.seq
    }

    public func pullChat(after: Int64, limit: Int = 100) async throws -> ChatPage {
        let (data, _) = try await load("GET", "chat/events", query: ["after": String(after), "limit": String(limit)], body: nil, token: try await token())
        let page = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [String: Any] ?? [:]
        let events = try (page["events"] as? [[String: Any]] ?? []).compactMap { event -> ChatIncoming? in
            guard let seq = (event["seq"] as? NSNumber)?.int64Value, let conversation = event["conversation"] as? String,
                  let turnId = (event["turnId"] as? String).flatMap({ EntityID($0) }), let deviceId = (event["deviceId"] as? String).flatMap({ EntityID($0) }),
                  let payload = event["payload"] else { return nil }
            return ChatIncoming(seq: seq, conversation: conversation, turnId: turnId, deviceId: deviceId, payload: try JSONSerialization.data(withJSONObject: payload))
        }
        return ChatPage(events: events, hasMore: page["hasMore"] as? Bool ?? false)
    }

    public func requestChatTransfer() async throws -> ChatTransfer {
        struct Requested: Decodable { var id: String }
        return ChatTransfer(id: try await request("POST", "chat/transfers", body: Data("{}".utf8), token: try await token(), as: Requested.self).value.id, deviceId: actorId)
    }

    public func claimChatTransfer(_ transfer: ChatTransfer) async throws {
        _ = try await load("POST", "chat/transfers/\(transfer.id)/claim", body: Data("{}".utf8), token: try await token())
    }

    public func finishChatTransfer(_ transfer: ChatTransfer) async throws {
        _ = try await load("POST", "chat/transfers/\(transfer.id)/finish", body: Data("{}".utf8), token: try await token())
    }

    public func ackChat(seq: Int64) async throws {
        _ = try await load("POST", "chat/cursor", body: try JSONSerialization.data(withJSONObject: ["seq": seq]), token: try await token())
    }

    public func missingChatBlobs(_ hashes: [String]) async throws -> Set<String> {
        struct Missing: Decodable { var missing: [String] }
        var missing: Set<String> = []
        for start in stride(from: 0, to: hashes.count, by: 16) {
            let body = try JSONEncoder().encode(["sha256": Array(hashes[start..<min(start + 16, hashes.count)])])
            missing.formUnion(try await request("POST", "chat/blobs/missing", body: body, token: try await token(), as: Missing.self).value.missing)
        }
        return missing
    }

    public func putChatBlob(_ image: ChatImage, data: Data) async throws {
        _ = try await load("PUT", "chat/blobs/\(image.sha256)", body: data, token: try await token(), contentType: image.mimeType)
    }

    public func chatBlob(_ image: ChatImage) async throws -> Data? {
        do {
            return try await load("GET", "chat/blobs/\(image.sha256)", body: nil, token: try await token()).0
        } catch RelayError.rejected(404, _) {
            return nil
        }
    }
}
