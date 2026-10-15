import UIKit

@MainActor
enum PaywallViews {
    static func label(_ text: String?, style: UIFont.TextStyle = .body, weight: UIFont.Weight = .regular, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.text = text
        let descriptor = UIFont.appPreferredFont(forTextStyle: style).fontDescriptor
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue]])
        label.font = UIFont(descriptor: descriptor, size: 0)
        label.textColor = color
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    static func stack(_ views: [UIView], axis: NSLayoutConstraint.Axis = .vertical, spacing: CGFloat = Spacing.s, inset: CGFloat = 0) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = axis
        stack.spacing = spacing
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        return stack
    }

    static func pin(_ child: UIView, in parent: UIView) {
        child.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(child)
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    static func detail(symbol: String, title: String, detail: String) -> UIView {
        let icon = UIImageView(image: MusubiIcon.uiImage(for: symbol))
        icon.contentMode = .scaleAspectFit
        icon.isAccessibilityElement = false
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let row = stack([icon, stack([label(title, style: .subheadline, weight: .semibold),
                                     label(detail, style: .footnote, color: .secondaryLabel)], spacing: 2)], axis: .horizontal, spacing: Spacing.m)
        row.alignment = .center
        row.shouldGroupAccessibilityChildren = true
        return row
    }
}

final class PaywallCell: UICollectionViewCell {
    func show(_ content: UIView) {
        contentView.subviews.forEach { $0.removeFromSuperview() }
        PaywallViews.pin(content, in: contentView)
    }
}
