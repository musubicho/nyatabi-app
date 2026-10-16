import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum GroupMedia {
    struct Entry {
        var item: MediaItem
        var messageId: EntityID
        var picture: Int
        var image: GroupImage?
        var mine: Bool
    }

    static func id(_ messageId: EntityID, _ picture: Int) -> String { "group-\(messageId.description)-\(picture)" }

    static func position(of messageId: EntityID, picture: Int, in entries: [Entry]) -> Int? {
        entries.firstIndex { $0.messageId == messageId && $0.picture == picture }
    }

    static func entries(messages: [GroupMessage], drafts: [GroupDraft], people: GroupPeople, me: GroupIdentity, trip: String, directory: URL) -> [Entry] {
        let sent = messages.filter { !$0.isRecalled }.flatMap { message in
            let header = header(name: people.name(of: message), participantId: message.senderParticipantId, at: message.createdAt, trip: trip, people: people)
            return message.images.enumerated().compactMap { offset, image -> Entry? in
                guard !image.isDeleted else { return nil }
                let source = MediaImageSource(thumbnail: GroupImageCache.shared.memoryCached(ledgerId: message.ledgerId, sha256: image.thumb), thumbhash: image.thumbhash,
                                              size: CGSize(width: image.width, height: image.height)) { _ in
                    await GroupImageCache.shared.image(ledgerId: message.ledgerId, sha256: image.sha256)
                }
                return Entry(item: MediaItem(id: id(message.id, offset), header: header, caption: message.body, content: .image(source)),
                             messageId: message.id, picture: offset, image: image, mine: message.isMine(me))
            }
        }
        let pending = drafts.flatMap { draft in
            let header = header(name: draft.senderName, participantId: draft.participantId, at: draft.createdAt, trip: trip, people: people)
            return draft.images.enumerated().map { offset, image in
                let original = directory.appending(path: image.file)
                let source = MediaImageSource(thumbnail: UIImage(contentsOfFile: directory.appending(path: image.thumbFile).path), thumbhash: image.thumbhash,
                                              size: CGSize(width: image.width, height: image.height)) { _ in UIImage(contentsOfFile: original.path) }
                return Entry(item: MediaItem(id: id(draft.id, offset), header: header, caption: draft.body, content: .image(source)),
                             messageId: draft.id, picture: offset, image: nil, mine: true)
            }
        }
        return sent + pending
    }

    private static func header(name: String, participantId: String, at date: Date, trip: String, people: GroupPeople) -> MediaHeader {
        MediaHeader(leading: .person(name: name, avatar: people.participants[participantId]?.avatar), title: name,
                    subtitle: "\(date.formatted(date: .abbreviated, time: .shortened)) · \(trip)")
    }
}
