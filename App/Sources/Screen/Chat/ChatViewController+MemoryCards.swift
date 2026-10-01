import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func memoryWrittenRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            cell.contentConfiguration = UIHostingConfiguration {
                MemoryWrittenView(items: MemoryNotice.decode(message.payload)) { [weak self] in self?.showMemories() }
                    .id(message.id)
            }
            .margins(.vertical, 2)
        }
    }

    func memoryUsedRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { cell, _, message in
            cell.contentConfiguration = UIHostingConfiguration {
                MemoryUsedView(items: MemoryNotice.decode(message.payload))
                    .id(message.id)
            }
            .margins(.vertical, 2)
        }
    }

    func showMemories() {
        present(UINavigationController(rootViewController: AgentMemoryViewController()), animated: true)
    }
}
