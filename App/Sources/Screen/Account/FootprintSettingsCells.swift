import LedgerDomain
import UIKit

final class ChoiceChips: UIView {
    var onSelect: ((Int) -> Void)?
    private let titles: [String]
    private let stack = UIStackView()
    private var buttons: [UIButton] = []
    private var selected = 0
    private var enabled = true

    init(titles: [String], identifier: String) {
        self.titles = titles
        super.init(frame: .zero)
        stack.axis = .horizontal
        stack.spacing = Spacing.s
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
        for (index, title) in titles.enumerated() {
            let button = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in self?.onSelect?(index) })
            button.configuration?.title = title
            button.configuration?.cornerStyle = .capsule
            button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
            button.accessibilityIdentifier = "\(identifier)-\(index)"
            button.configuration?.titleLineBreakMode = .byClipping
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        updateAxis()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ChoiceChips, _) in
            view.update(selected: view.selected, enabled: view.enabled)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func updateAxis() {
        let category = traitCollection.preferredContentSizeCategory
        let vertical = category.isAccessibilityCategory || [.extraExtraLarge, .extraExtraExtraLarge].contains(category)
        stack.axis = vertical ? .vertical : .horizontal
        stack.alignment = vertical ? .leading : .center
    }

    func update(selected: Int, enabled: Bool) {
        self.selected = selected
        self.enabled = enabled
        updateAxis()
        for (index, button) in buttons.enumerated() {
            let chosen = index == selected
            button.isEnabled = enabled
            button.isSelected = chosen
            button.configuration?.baseForegroundColor = chosen ? .tintColor : .label
            button.configuration?.background.backgroundColor = chosen ? UIColor.tintColor.withAlphaComponent(0.1) : UIColor.label.withAlphaComponent(0.06)
            var attributes = AttributeContainer()
            attributes.font = UIFont.appPreferredFont(forTextStyle: .subheadline, compatibleWith: traitCollection).withWeight(chosen ? .semibold : .regular)
            button.configuration?.attributedTitle = AttributedString(titles[index], attributes: attributes)
            button.invalidateIntrinsicContentSize()
            button.accessibilityTraits = chosen ? [.button, .selected] : .button
        }
    }
}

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
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [labels, chevron])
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
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
