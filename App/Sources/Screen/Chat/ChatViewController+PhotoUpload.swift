import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor final class ChatPhotoUploads {
    var progress: [EntityID: Double] = [:]
    var states: [EntityID: [(id: EntityID, state: PhotoUploadState)]] = [:]
    var lastRefresh = Date.distantPast
}

extension ChatViewController {
    func bindPhotoUploads() {
        session.onPhotoProgress = { [weak self] id, fraction in
            guard let self else { return }
            photoUploads.progress[id] = fraction
            // Progress arrives many times a second; redraw at most ten times, and always for a finished photo.
            guard fraction >= 1 || Date().timeIntervalSince(photoUploads.lastRefresh) > 0.1 else { return }
            refreshPhotoMessages()
        }
    }

    // Upload states live in messageImage, which the message observation does not watch, so photo messages still uploading are redrawn by hand.
    func refreshPhotoMessages() {
        photoUploads.lastRefresh = Date()
        let unsettled = photoUploads.states.filter { $0.value.contains { $0.state != .uploaded } }.map(\.key)
        for messageId in unsettled {
            images[messageId] = bubblePhotos(messageId)
            refreshPlaceRow(for: messageId)
        }
    }

    func photoUploadOverlays(_ messageId: EntityID) -> [BubbleUpload?] {
        let retrying = pendingTaps.photos.contains(messageId)
        return (photoUploads.states[messageId] ?? []).map { photo in
            switch photo.state {
            case .uploaded: nil
            case .pending: .uploading(photoUploads.progress[photo.id] ?? 0)
            case .failed(let reason): retrying ? .uploading(0) : .failed(reason)
            }
        }
    }

    func photoFailureActions(_ message: Message) -> PhotoFailureActions? {
        let states = photoUploads.states[message.id] ?? []
        let failed = states.filter { if case .failed = $0.state { true } else { false } }.count
        guard failed > 0, !pendingTaps.photos.contains(message.id) else { return nil }
        let latest = latestUserMessage?.id == message.id && !session.isStreaming && !isReadOnlyLedger
        let otherPhotos = states.count > failed
        let rest: String? = if otherPhotos {
            failed == 1 ? String(localized: "Send Without This Photo") : String(localized: "Send Without These Photos")
        } else if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !message.places.isEmpty {
            String(localized: "Send Text Only")
        } else {
            nil
        }
        return PhotoFailureActions(canSend: latest, sendRestTitle: rest, onRetry: { [weak self] in
            self?.photoTap(message.id) { try $0.retryPhotos(messageId: message.id) }
        }, onSendRest: { [weak self] in
            self?.photoTap(message.id) { try $0.sendWithoutFailedPhotos(messageId: message.id) }
        }, onDelete: { [weak self] in
            self?.confirmDeleteUnsent(message.id)
        })
    }

    func confirmDeleteUnsent(_ messageId: EntityID) {
        let alert = UIAlertController(title: String(localized: "Delete this message?"),
                                      message: String(localized: "It was never sent. Its text and photos are removed from this chat."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
            self?.photoAction { try $0.deleteUnsent(messageId: messageId) }
        })
        present(alert, animated: true)
    }

    func photoAction(_ work: (ChatSession) throws -> Void) {
        do {
            try work(session)
            refreshPhotoMessages()
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't retry"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
        }
    }
}
