import UIKit

extension UICollectionView {
    static let readableCardWidth: CGFloat = 560

    func capContentWidth(at width: CGFloat = UICollectionView.readableCardWidth) {
        let side = max(0, (bounds.width - width) / 2).rounded()
        guard contentInset.left != side else { return }
        contentInset.left = side
        contentInset.right = side
    }
}
