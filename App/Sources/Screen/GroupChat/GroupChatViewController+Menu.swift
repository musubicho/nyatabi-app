import LedgerDomain
import LedgerPersistence
import UIKit

extension GroupChatViewController {
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let id = dataSource.itemIdentifier(for: indexPath)?.messageId, let row = rows[id], !row.recalled else { return nil }
        menuTarget = id
        return UIContextMenuConfiguration(identifier: id.description as NSString, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            if row.status != .sent { return draftMenu(row) }
            return messageMenu(row)
        }
    }

    // A preview made from the cell stays its stand-in until the dismissal completes, about a second after it looks done, and a
    // row resized before then draws off by half the change. The menu lifts a snapshot instead while the row hides; once the
    // snapshot is back in place the row takes over and pending updates render.
    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                        highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        restoreMenuSource()
        menuHold += 1
        guard let cell = collectionView.cellForItem(at: indexPath),
              let snapshot = cell.contentView.snapshotView(afterScreenUpdates: false) else { return nil }
        menuPreview = (cell.contentView, snapshot)
        cell.contentView.alpha = 0
        return targetedPreview(snapshot, at: cell)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                        dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        guard let (_, snapshot) = menuPreview, let cell = collectionView.cellForItem(at: indexPath) else { return nil }
        return targetedPreview(snapshot, at: cell)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        holdRender(.menu)
        showReactionBar()
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        reactionBar.hide()
        let hold = menuHold
        let release = { [weak self] in
            guard let self, menuHold == hold else { return }
            restoreMenuSource()
            releaseRender(.menu)
        }
        guard let animator else { return release() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: release)
        animator.addCompletion(release)
    }

    func restoreMenuSource() {
        guard let (source, snapshot) = menuPreview else { return }
        menuPreview = nil
        snapshot.alpha = 0
        source.alpha = 1
    }

    private func targetedPreview(_ view: UIView, at cell: UICollectionViewCell) -> UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        let center = cell.convert(CGPoint(x: cell.contentView.frame.midX, y: cell.contentView.frame.midY), to: collectionView)
        return UITargetedPreview(view: view, parameters: parameters, target: UIPreviewTarget(container: collectionView, center: center))
    }

    private var reactsInBar: Bool { !isReadOnly && isOnline && !UIAccessibility.isVoiceOverRunning }

    private func showReactionBar() {
        guard reactsInBar, let id = menuTarget, let row = rows[id], row.status == .sent, let (source, _) = menuPreview,
              let scene = view.window?.windowScene else { return }
        reactionBar.onPick = { [weak self] emoji in
            self?.toggle(emoji, on: id)
            self?.collectionView.contextMenuInteraction?.dismissMenu()
        }
        let selected = Set(row.reactions.filter(\.mine).map(\.emoji))
        let frame = source.convert(source.bounds, to: nil)
        reactionBar.show(selected: selected, source: frame, in: scene, mine: row.mine)
    }

    private func messageMenu(_ row: GroupRow) -> UIMenu {
        let online = isOnline
        var actions: [UIMenuElement] = []
        if !isReadOnly {
            if online, UIAccessibility.isVoiceOverRunning {
                let emoji = GroupRow.emoji.map { emoji in
                    let action = UIAction(title: emoji) { [weak self] _ in self?.toggle(emoji, on: row.id) }
                    action.state = row.reactions.contains { $0.emoji == emoji && $0.mine } ? .on : .off
                    return action
                }
                actions.append(UIMenu(title: String(localized: "React"), image: MusubiIcon.menuImage(for: "face.smiling"), children: emoji))
            }
            actions.append(UIAction(title: String(localized: "Reply"), musubi: "arrowshape.turn.up.left") { [weak self] _ in
                self?.startReply(to: row.id)
            })
        }
        if !row.body.isEmpty {
            actions.append(UIAction(title: String(localized: "Copy"), musubi: "doc.on.doc") { _ in
                UIPasteboard.general.string = row.body
            })
        }
        if row.mine, !isReadOnly, let message = timeline?.messages.first(where: { $0.id == row.id }) {
            if row.fromThisDevice, message.isActiveLive(at: Date()) {
                let stop = UIAction(title: String(localized: "Stop Sharing"), musubi: "location.slash") { [weak self] _ in self?.stopLiveSharing() }
                if !online { stop.attributes = .disabled }
                actions.append(stop)
            }
            if message.kind == .text || message.kind == .image, !message.body.isEmpty, message.createdAt > Date().addingTimeInterval(-48 * 3600) {
                let edit = UIAction(title: String(localized: "Edit"), musubi: "pencil") { [weak self] _ in self?.startEditing(message) }
                if !online { edit.attributes = .disabled }
                actions.append(edit)
            }
            let recall = UIAction(title: String(localized: "Recall"), musubi: "arrow.uturn.backward",
                                  attributes: online ? .destructive : [.destructive, .disabled]) { [weak self] _ in self?.confirmRecall(row.id) }
            actions.append(recall)
        }
        return UIMenu(children: actions)
    }

    private func draftMenu(_ row: GroupRow) -> UIMenu {
        var actions: [UIMenuElement] = []
        var title = ""
        if case let .failed(code) = row.status {
            title = GroupText.failure(code)
            if code == "STORAGE_FULL" {
                actions.append(UIAction(title: String(localized: "Manage Storage"), musubi: "internaldrive") { [weak self] _ in self?.openStorage() })
            }
            if GroupText.retryable(code) {
                actions.append(UIAction(title: String(localized: "Try Again"), musubi: "arrow.clockwise") { [weak self] _ in self?.retry(row.id) })
            }
        }
        if !row.body.isEmpty {
            actions.append(UIAction(title: String(localized: "Copy"), musubi: "doc.on.doc") { _ in UIPasteboard.general.string = row.body })
        }
        actions.append(UIAction(title: String(localized: "Delete"), musubi: "trash", attributes: .destructive) { [weak self] _ in
            self?.discard(row.id)
        })
        return UIMenu(title: title, children: actions)
    }

    private func confirmRecall(_ id: EntityID) {
        let alert = UIAlertController(title: String(localized: "Recall this message?"),
                                      message: String(localized: "Everyone on the trip will see that you recalled a message."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Recall"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            let ledgerId = ledger.id
            Task {
                do {
                    try await AppServices.group.recall(ledgerId: ledgerId, id: id)
                } catch {
                    Toast.show(String(localized: "Couldn't recall"), detail: NetworkFailure.message(error), style: .failure)
                }
            }
        })
        present(alert, animated: true)
    }
}
