import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

// A cloud turn's photos go to the relay first; the reply starts only once the relay has all of them, so a failed upload stays on its message.
extension DeviceRunner {
    func sendPhotos(_ text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource]) throws -> EntityID {
        let messageId = try store.beginPhotoMessage(conversationId: conversation.id, text: text, images: images, files: files, places: places, sources: sources)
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

    // Sent while the AI consent check runs: the message shows at once and its turn waits for sendHeld (or declineHeld). A cloud turn's
    // photos wait as pending uploads, so a declined check leaves them failed with their usual Try Again.
    func hold(_ text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource]) throws -> EntityID {
        try requireLedgerAccess()
        guard !isRunning else { throw AgentStoreError.busy(.runnerSend) }
        if cloud != nil, !images.isEmpty {
            return try store.beginPhotoMessage(conversationId: conversation.id, text: text, images: images, files: files, places: places, sources: sources)
        }
        return try store.beginHeldMessage(conversationId: conversation.id, text: text, images: images, files: files, places: places, sources: sources)
    }

    func sendHeld(messageId: EntityID) throws {
        try requireLedgerAccess()
        guard !isRunning else { throw AgentStoreError.busy(.runnerSend) }
        if try store.photoUploads(messageId: messageId).isEmpty {
            run(try store.startUploadedTurn(conversationId: conversation.id, userMessageId: messageId))
        } else {
            uploadPhotos(messageId)
        }
    }

    func declineHeld(messageId: EntityID) {
        try? store.failPendingPhotos(messageId: messageId)
        onChange?()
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
