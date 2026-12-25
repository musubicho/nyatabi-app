import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

// A cloud turn's photos go to the relay first; the reply starts only once the relay has all of them, so a failed upload stays on its message.
extension DeviceRunner {
    func sendPhotos(_ text: String, images: [AgentImage], places: [Candidate], sources: [SharedSource]) throws -> EntityID {
        let messageId = try store.beginPhotoMessage(conversationId: conversation.id, text: text, images: images, places: places, sources: sources)
        uploadPhotos(messageId)
        return messageId
    }

    func retryPhotos(messageId: EntityID) throws {
        guard !isRunning else { throw AgentStoreError.busy(.runnerRetry) }
        try store.markPhotosPending(messageId: messageId)
        uploadPhotos(messageId)
    }

    func sendWithoutFailedPhotos(messageId: EntityID) throws {
        guard !isRunning else { throw AgentStoreError.busy(.runnerSend) }
        try store.dropFailedPhotos(messageId: messageId)
        run(try store.startUploadedTurn(conversationId: conversation.id, userMessageId: messageId))
    }

    func deleteUnsent(messageId: EntityID) throws {
        guard uploading == nil else { throw AgentStoreError.busy(.runnerSend) }
        try store.deleteUnsentMessage(messageId: messageId)
        onChange?()
    }

    private func uploadPhotos(_ messageId: EntityID) {
        let upload = photoUploader ?? { [store] messageId, progress in
            await ChatPhotoUploader(store: store, client: AppServices.relay).upload(messageId: messageId, progress: progress)
        }
        let report: @Sendable (EntityID, Double) -> Void = { [weak self] id, fraction in
            Task { @MainActor in self?.onPhotoProgress?(id, fraction) }
        }
        uploading = Task { [self] in
            let uploaded = await upload(messageId, report)
            uploading = nil
            guard uploaded, !Task.isCancelled else {
                onChange?()
                return
            }
            do {
                run(try store.startUploadedTurn(conversationId: conversation.id, userMessageId: messageId))
            } catch {
                await NetworkDiagnostics.shared.record(.init("chat.photo.start", operationID: messageId.description), phase: "failed", error: error)
                self.report(NetworkFailure.message(error))
                onChange?()
            }
        }
        onChange?()
    }
}
