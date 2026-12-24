import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor enum GroupNotices {
    static var visibleLedgerId: EntityID?

    static func attach(_ group: GroupSync) async {
        await group.onLiveMessage { message in
            Task { @MainActor in show(message) }
        }
    }

    static func show(_ message: GroupMessage) {
        guard UIApplication.shared.applicationState == .active, message.ledgerId != visibleLedgerId,
              let ledger = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: message.ledgerId.description) }) else { return }
        let people = GroupPeople.load(ledgerId: message.ledgerId)
        let mentioned = people.mentionsMe(message)
        let muted = (try? AppServices.groupStore.state(ledgerId: message.ledgerId))?.isMuted() ?? false
        guard !muted || mentioned else { return }
        if LedgerAccess.shared.isLocked(message.ledgerId) {
            Toast.show(String(localized: "New message in a locked ledger")) {
                GroupRoute.push(message.ledgerId, message: message.id)
            }
            return
        }
        let sender = people.participants[message.senderParticipantId]
        let key = "group-\(message.ledgerId.description)"
        let photos = message.images.filter { $0.deleted != true }
        Toast.notify(Toast.Notice(key: key, sender: .init(name: people.name(of: message), avatar: sender?.avatar, isAgent: message.isAgent), place: ledger.name,
                                  body: body(of: message), photos: photos.count, mentioned: mentioned) {
            GroupRoute.push(message.ledgerId, message: message.id)
        })
        guard let first = photos.first else { return }
        Task {
            guard let image = await GroupImageCache.shared.image(ledgerId: message.ledgerId, sha256: first.thumb) else { return }
            Toast.updateNotice(key: key, thumbnail: image.preparingThumbnail(of: CGSize(width: 126, height: 126)) ?? image)
        }
    }

    static func body(of message: GroupMessage) -> String {
        switch message.kind {
        case .location, .liveLocation, .agentCard, .poll, .weatherCard, .unsupported: GroupRow.preview(of: message)
        case .text, .image: MarkdownPlain.text(message.body)
        }
    }
}
