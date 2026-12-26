import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence

// Puts a cloud turn's photos on the relay before the turn starts. Each photo ends uploaded or failed with a reason code the chat shows.
public struct ChatPhotoUploader: Sendable {
    public let store: LedgerStore
    public let client: RelayClient

    public init(store: LedgerStore, client: RelayClient) {
        self.store = store
        self.client = client
    }

    // True when the relay has every photo of the message.
    public func upload(messageId: EntityID, progress: @escaping @Sendable (EntityID, Double) -> Void) async -> Bool {
        let photos: [PhotoUpload]
        do { photos = try store.photoUploads(messageId: messageId) } catch {
            await NetworkDiagnostics.shared.record(.init("chat.photo.upload"), phase: "failed", error: error)
            return false
        }
        let missing: Set<String>
        do {
            missing = try await client.missingChatBlobs(photos.map(\.sha256))
        } catch {
            fail(photos, error)
            return false
        }
        var uploaded = true
        for photo in photos {
            do {
                if missing.contains(photo.sha256) {
                    guard let data = try store.photoUploadData(imageId: photo.id) else { throw AgentStoreError.invalidMessage(.imageMissing) }
                    try await client.putChatBlob(sha256: photo.sha256, mimeType: photo.mimeType, data: data) { progress(photo.id, $0) }
                }
                try store.markPhotoUploaded(imageId: photo.id)
                progress(photo.id, 1)
            } catch {
                fail([photo], error)
                uploaded = false
            }
        }
        return uploaded
    }

    private func fail(_ photos: [PhotoUpload], _ error: Error) {
        let reason = Self.reason(error)
        for photo in photos { try? store.markPhotoFailed(imageId: photo.id, reason: reason) }
        Task { await NetworkDiagnostics.shared.record(.init("chat.photo.upload"), phase: "failed", error: error) }
    }

    static func reason(_ error: Error) -> String {
        switch error {
        case is CancellationError: "cancelled"
        case RelayError.offline, RelayError.network: "offline"
        case RelayError.rejected(413, "STORAGE_FULL"): "storageFull"
        case RelayError.tooLarge: "tooLarge"
        // "server:<CODE>" keeps the refusal's code for the failure menu; older rows hold a bare "server".
        default: (error as? RelayError)?.serverCode.map(AgentFailure.server) ?? "server"
        }
    }
}
