import LedgerDomain
import LedgerPersistence
import UIKit

extension GroupChatViewController {
    func openPicture(_ index: Int, in id: EntityID) {
        guard let me, let timeline else { return }
        let entries = GroupMedia.entries(messages: timeline.messages, drafts: timeline.drafts, people: people, me: me, trip: ledger.name,
                                         directory: AppServices.groupDrafts)
        guard let position = GroupMedia.position(of: id, picture: index, in: entries) else { return }
        let viewer = MediaViewerController(items: entries.map(\.item), index: position)
        viewer.sourceView = { item in MediaAnchors.view(for: item.id) }
        viewer.menu = { [weak self, weak viewer] item, image in
            guard let self, let viewer, let entry = entries.first(where: { $0.item.id == item.id }) else { return [] }
            return pictureMenu(entry, image: image, viewer: viewer)
        }
        viewer.present(from: self)
    }

    private func pictureMenu(_ entry: GroupMedia.Entry, image: UIImage?, viewer: MediaViewerController) -> [UIMenuElement] {
        var actions = MediaViewerController.standardActions(image: image, sourceView: viewer.more)
        actions.append(UIAction(title: String(localized: "Show in Chat"), musubi: "bubble.left.and.bubble.right") { [weak self, weak viewer] _ in
            viewer?.closeViewer { self?.focus(on: entry.messageId) }
        })
        if let image = entry.image {
            let delete = UIAction(title: String(localized: "Delete Photo"), musubi: "trash", attributes: .destructive) { [weak self, weak viewer] _ in
                guard let viewer else { return }
                self?.confirmDelete(image, from: viewer)
            }
            actions.append(UIMenu(options: .displayInline, children: [delete]))
        }
        return actions
    }

    private func confirmDelete(_ image: GroupImage, from viewer: MediaViewerController) {
        let ledgerId = ledger.id
        let alert = UIAlertController(title: String(localized: "Delete this photo?"),
                                      message: String(localized: "Only this iPhone's saved copy is deleted. Other members keep their copies. The cloud copy may have expired."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak viewer] _ in
            Task {
                do {
                    try AppServices.store.deleteGroupPhotos(owner: AppServices.photoOwner, items: [(ledgerId: ledgerId, sha256: image.sha256)])
                    GroupImageCache.shared.clear()
                    viewer?.closeViewer()
                } catch {
                    Toast.show(String(localized: "Couldn't delete"), detail: NetworkFailure.message(error), style: .failure)
                }
            }
        })
        viewer.present(alert, animated: true)
    }
}
