import UIKit

extension NSCollectionLayoutSection {
    static let readableCardWidth: CGFloat = 560

    func capWidth(in environment: NSCollectionLayoutEnvironment, to width: CGFloat = NSCollectionLayoutSection.readableCardWidth) {
        let side = max(0, (environment.container.effectiveContentSize.width - width) / 2).rounded()
        contentInsets.leading += side
        contentInsets.trailing += side
    }
}
