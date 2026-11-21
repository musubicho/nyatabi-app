import LedgerDomain
import UIKit

final class HostedViewCell: UICollectionViewListCell {
    enum Placement { case leading(inset: CGFloat), trailing, fill(height: CGFloat) }

    private weak var hosted: UIView?

    func host(_ next: UIView, _ placement: Placement) {
        guard hosted !== next || next.superview !== contentView else { return }
        if let hosted, hosted.superview === contentView { hosted.removeFromSuperview() }
        next.removeFromSuperview()
        hosted = next
        next.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(next)
        let margins = contentView.layoutMarginsGuide
        switch placement {
        case .leading(let inset):
            NSLayoutConstraint.activate([
                next.topAnchor.constraint(equalTo: contentView.topAnchor),
                next.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
                next.leadingAnchor.constraint(equalTo: margins.leadingAnchor, constant: inset),
                next.trailingAnchor.constraint(lessThanOrEqualTo: margins.trailingAnchor),
            ])
        case .trailing:
            NSLayoutConstraint.activate([
                next.topAnchor.constraint(equalTo: contentView.topAnchor),
                next.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
                next.leadingAnchor.constraint(greaterThanOrEqualTo: margins.leadingAnchor),
                next.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            ])
        case .fill(let height):
            NSLayoutConstraint.activate([
                next.topAnchor.constraint(equalTo: contentView.topAnchor),
                next.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                next.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                next.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                next.heightAnchor.constraint(equalToConstant: height),
            ])
        }
    }
}

final class LifetimeCardCell: UICollectionViewListCell {
    let thumbnail = FootprintMapThumbnailView()
    let title = UILabel()
    let subtitle = UILabel()
    var action = UIButton.capsule(.neutral)
    private let actionSlot = UIStackView()
    private var actionKind = CapsuleKind.neutral
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = UIFontMetrics(forTextStyle: .body).appScaledFont(for: AppTypography.baseFont(.body).withWeight(.medium))
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        subtitle.font = UIFontMetrics(forTextStyle: .footnote).appScaledFont(for: .monospacedDigitSystemFont(ofSize: AppTypography.baseFont(.footnote).pointSize, weight: .regular))
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [title, subtitle])
        labels.axis = .vertical
        labels.spacing = 2
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        action.isHidden = true
        action.setContentHuggingPriority(.required, for: .horizontal)
        actionSlot.addArrangedSubview(action)
        let row = UIStackView(arrangedSubviews: [labels, actionSlot, chevron])
        row.alignment = .center
        row.spacing = Spacing.m
        for view in [thumbnail, row] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            thumbnail.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnail.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnail.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbnail.heightAnchor.constraint(equalToConstant: 140),
            row.topAnchor.constraint(equalTo: thumbnail.bottomAnchor, constant: Spacing.m),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "footprint-map"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func showAction(_ title: String?, kind: CapsuleKind = .neutral, handler: (() -> Void)?) {
        if kind != actionKind {
            actionKind = kind
            action.removeFromSuperview()
            action = UIButton.capsule(kind)
            action.setContentHuggingPriority(.required, for: .horizontal)
            actionSlot.addArrangedSubview(action)
        }
        actionSlot.isHidden = title == nil
        action.isHidden = title == nil
        chevron.isHidden = title != nil
        action.setTitle(title, for: .normal)
        action.removeTarget(nil, action: nil, for: .allEvents)
        accessibilityCustomActions = nil
        guard let title, let handler else { return }
        action.addAction(UIAction { _ in handler() }, for: .primaryActionTriggered)
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: title) { _ in handler(); return true }]
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
