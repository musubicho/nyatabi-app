import UIKit

extension NSCollectionLayoutSection {
    static let readableCardWidth: CGFloat = 560

    func capWidth(in environment: NSCollectionLayoutEnvironment, to width: CGFloat = NSCollectionLayoutSection.readableCardWidth) {
        let side = max(0, (environment.container.effectiveContentSize.width - width) / 2).rounded()
        contentInsets.leading += side
        contentInsets.trailing += side
    }
}

extension UIView {
    static let readableBarWidth = NSCollectionLayoutSection.readableCardWidth + Spacing.m * 2

    func readableWidth(in guide: UILayoutGuide) -> [NSLayoutConstraint] {
        let fill = widthAnchor.constraint(equalTo: guide.widthAnchor)
        fill.priority = .defaultHigh
        return [
            centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor),
            widthAnchor.constraint(lessThanOrEqualToConstant: Self.readableBarWidth),
            fill,
        ]
    }
}
