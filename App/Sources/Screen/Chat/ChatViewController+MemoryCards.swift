import LedgerAgent
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func memoryCardRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let id = message.id
            cell.contentConfiguration = MemoryCardConfiguration(
                used: message.kind == .memoryUsed, items: MemoryNotice.decode(message.payload), state: memoryCards[id] ?? MemoryCardState(),
                onToggle: { [weak self] expanded in
                    self?.retainVisibleBottom()
                    self?.memoryCards[id, default: MemoryCardState()].expanded = expanded
                },
                onFlip: { [weak self] item in self?.flipMemory(item, in: id) },
                onManage: { [weak self] in self?.showMemories() })
        }
    }

    private func flipMemory(_ item: MemoryNotice, in messageId: EntityID) {
        let flipped = memoryCards[messageId]?.flipped.contains(item.id) == true
        let restore = item.isForget || flipped
        Task {
            let error = await MemoryActions.run { relay, token in
                if restore { try await relay.restoreMemory(sessionToken: token, id: item.id) } else { try await relay.forgetMemory(sessionToken: token, id: item.id) }
            }
            var state = memoryCards[messageId] ?? MemoryCardState()
            state.error = error
            if error == nil { if flipped { state.flipped.remove(item.id) } else { state.flipped.insert(item.id) } }
            memoryCards[messageId] = state
            refreshPlaceRow(for: messageId)
        }
    }

    func showMemories() {
        Task { @MainActor in
            guard await LedgerAccess.shared.require(LedgerAccess.shared.protectedIds) else { return }
            present(UINavigationController(rootViewController: AgentMemoryViewController()), animated: true)
        }
    }
}
