import UIKit

enum RenderHold {
    case menu, flight
}

extension GroupChatViewController {
    var bottomOffset: CGFloat {
        let inset = collectionView.adjustedContentInset
        return max(-inset.top, collectionView.contentSize.height - collectionView.bounds.height + inset.bottom)
    }

    // An animated reconfigure grows the row in one pass and corrects the scroll in another, so the bubbles above it jump.
    // The list settles at once instead and every visible row glides from where it was on one curve.
    func resize(_ snapshot: NSDiffableDataSourceSnapshot<Int, GroupItem>, anchoredToBottom: Bool, timelineChanged: Bool) {
        let anchored = anchoredToBottom && !collectionView.isDragging && !collectionView.isDecelerating
        collectionView.layoutIfNeeded()
        let before = screenPositions()
        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
            collectionView.layoutIfNeeded()
            alignToBottom()
            if anchored { collectionView.contentOffset.y = bottomOffset }
            collectionView.layoutIfNeeded()
        }
        let moved = glide(from: before)
        UIView.animate(springDuration: 0.35, bounce: 0, options: [.allowUserInteraction]) {
            moved.forEach { $0.transform = .identity }
        } completion: { [weak self] _ in
            self?.finishRender(timelineChanged: timelineChanged)
        }
    }

    func holdRender(_ reason: RenderHold) {
        renderHolds.insert(reason)
    }

    func releaseRender(_ reason: RenderHold) {
        guard renderHolds.remove(reason) != nil, renderHolds.isEmpty else { return }
        render()
    }

    struct Position {
        var cell: CGFloat
        var bubble: CGFloat?
    }

    func screenPositions() -> [GroupItem: Position] {
        var positions: [GroupItem: Position] = [:]
        for path in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: path) else { continue }
            positions[item] = position(at: path)
        }
        return positions
    }

    private func position(at path: IndexPath) -> Position? {
        guard let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return nil }
        let top = collectionView.contentOffset.y
        let bubble = collectionView.cellForItem(at: path).flatMap { sendBubbleAnchor(in: $0.contentView) }
        return Position(cell: frame.minY - top, bubble: bubble.map { $0.convert($0.bounds, to: collectionView).minY - top })
    }

    // A row whose content changes height can shift its bubble inside the cell, so the bubble is what glides when there is one.
    func glide(from before: [GroupItem: Position], within limit: CGFloat = .infinity) -> [UICollectionViewCell] {
        let paths = collectionView.indexPathsForVisibleItems.sorted()
        var deltas: [IndexPath: CGFloat] = [:]
        for path in paths {
            guard let item = dataSource.itemIdentifier(for: path), let old = before[item], let new = position(at: path) else { continue }
            if let from = old.bubble, let to = new.bubble { deltas[path] = from - to } else { deltas[path] = old.cell - new.cell }
        }
        guard deltas.values.allSatisfy({ abs($0) <= limit }) else { return [] }
        var moved: [UICollectionViewCell] = []
        for (index, path) in paths.enumerated() {
            let neighbour = paths[..<index].reversed().first { deltas[$0] != nil } ?? paths[index...].first { deltas[$0] != nil }
            guard let delta = deltas[path] ?? neighbour.flatMap({ deltas[$0] }), abs(delta) > 0.5,
                  let cell = collectionView.cellForItem(at: path) else { continue }
            cell.transform = CGAffineTransform(translationX: 0, y: delta)
            moved.append(cell)
        }
        return moved
    }
}
