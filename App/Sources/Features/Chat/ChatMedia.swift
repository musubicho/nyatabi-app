import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum ChatMedia {
    struct Photo {
        var id: EntityID
        var thumbnail: UIImage?
        var thumbhash: String?
        var removed: Bool
    }

    struct Turn {
        var messageId: EntityID
        var sentAt: Date
        var photos: [Photo]
    }

    static func id(_ messageId: EntityID, _ photo: Int) -> String { "chat-\(messageId.description)-\(photo)" }

    static func position(of messageId: EntityID, photo: Int, in items: [MediaItem]) -> Int? {
        items.firstIndex { $0.id == id(messageId, photo) }
    }

    static func items(_ turns: [Turn], place: String, original: @escaping @MainActor (EntityID) async -> UIImage?) -> [MediaItem] {
        turns.flatMap { turn in
            let header = MediaHeader(leading: .person(name: String(localized: "You"), avatar: nil), title: String(localized: "You"),
                                     subtitle: [turn.sentAt.formatted(date: .abbreviated, time: .shortened), place].filter { !$0.isEmpty }.joined(separator: " · "))
            return turn.photos.enumerated().compactMap { offset, photo -> MediaItem? in
                guard !photo.removed else { return nil }
                let source = MediaImageSource(thumbnail: photo.thumbnail, thumbhash: photo.thumbhash, size: photo.thumbnail?.size) { _ in await original(photo.id) }
                return MediaItem(id: id(turn.messageId, offset), header: header, content: .image(source))
            }
        }
    }

    static func turn(_ message: Message, store: LedgerStore) -> Turn? {
        let photos = (try? store.messagePhotos(messageId: message.id)) ?? []
        guard !photos.isEmpty else { return nil }
        return Turn(messageId: message.id, sentAt: message.createdAt, photos: photos.map {
            Photo(id: $0.id, thumbnail: $0.data.flatMap(UIImage.init(data:)), thumbhash: $0.thumbhash, removed: $0.removed)
        })
    }

    static func original(_ id: EntityID, store: LedgerStore) async -> UIImage? {
        if let data = await Task.detached(operation: { try? store.messageImageData(id: id) }).value { return UIImage(data: data) }
        guard let missing = try? store.missingOriginal(imageId: id), let data = try? await AppServices.relay.chatBlob(missing),
              (try? store.saveChatImage(missing, data: data)) == true else { return nil }
        return UIImage(data: data)
    }
}
