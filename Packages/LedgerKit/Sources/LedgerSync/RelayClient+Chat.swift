import Foundation
import LedgerDomain
import LedgerPersistence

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
        try await putChatBlob(sha256: image.sha256, mimeType: image.mimeType, data: data)
    }

    package func putChatBlob(sha256: String, mimeType: String, data: Data) async throws {
        _ = try await load("PUT", "chat/blobs/\(sha256)", body: data, token: try await token(), contentType: mimeType)
    }

    public func putChatBlob(sha256: String, mimeType: String, data: Data, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await load("PUT", "chat/blobs/\(sha256)", body: data, token: try await token(), contentType: mimeType, delegate: UploadProgress(progress))
    }


    public func chatBlob(_ image: ChatImage) async throws -> Data? {
        do {
            return try await load("GET", "chat/blobs/\(image.sha256)", body: nil, token: try await token()).0
        } catch RelayError.rejected(404, _) {
            return nil
        }
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    let report: @Sendable (Double) -> Void

    init(_ report: @escaping @Sendable (Double) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
