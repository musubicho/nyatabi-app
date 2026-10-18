import Foundation
import LedgerPersistence

extension GroupSync {
    // A local cache migration may finish after the connection's initial photo scan.
    public func downloadPendingPhotos() {
        guard isOnline else { return }
        queuePhotos([])
    }

    // Photo receipt is independent of the server-owned message cache. Serialized work bounds network and memory use.
    func queuePhotos(_ messages: [GroupMessage], live: Bool = false) {
        guard let photoStore, let photoClient else { return }
        let owner = userId ?? "device:\(deviceId.description)"
        for message in messages where !message.isRecalled {
            for image in message.images where !image.isDeleted {
                try? photoStore.rememberGroupPhoto(owner: owner, ledgerId: message.ledgerId, image: image, at: message.createdAt)
                if live { try? photoStore.forgetGroupPhotoUnavailable(owner: owner, ledgerId: message.ledgerId, hashes: [image.sha256, image.thumb]) }
            }
        }
        photoDownloadAgain = true
        guard photoDownloads == nil else { return }
        let generation = photoGeneration
        photoDownloads = Task {
            defer { if photoGeneration == generation { photoDownloads = nil } }
            repeat {
                guard !Task.isCancelled else { return }
                photoDownloadAgain = false
                let photos = (try? photoStore.storedGroupPhotos(owner: owner, includingPending: true)) ?? []
                for photo in photos {
                    for hash in [photo.thumbnailSha256, photo.sha256] {
                        guard !Task.isCancelled else { return }
                        guard (try? photoStore.canReceiveGroupPhoto(owner: owner, ledgerId: photo.ledgerId, sha256: hash)) == true,
                              (try? photoStore.isGroupPhotoUnavailable(owner: owner, ledgerId: photo.ledgerId, sha256: hash)) == false,
                              (try? photoStore.groupPhotoFile(owner: owner, ledgerId: photo.ledgerId, sha256: hash)) == nil else { continue }
                        do {
                            guard let data = try await photoClient.groupImage(ledgerId: photo.ledgerId, sha256: hash) else {
                                try? photoStore.markGroupPhotoUnavailable(owner: owner, ledgerId: photo.ledgerId, sha256: hash)
                                continue
                            }
                            guard !Task.isCancelled else { continue }
                            try photoStore.saveGroupPhotoFile(owner: owner, ledgerId: photo.ledgerId, sha256: hash, data: data)
                        } catch { continue }
                    }
                }
            } while photoDownloadAgain && !Task.isCancelled
        }
    }
}
