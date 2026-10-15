import UIKit

enum JourneyShareStyle {
    static let dayColors: [UIColor] = [0xC23B22, 0x1F7A85, 0x8A6200, 0x3F51A8, 0x2F7D32, 0x8A3F8F, 0x5E5248].map {
        UIColor(red: CGFloat(($0 >> 16) & 0xFF) / 255, green: CGFloat(($0 >> 8) & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1)
    }

    static func dayColor(_ day: Int) -> UIColor { dayColors[max(0, day - 1) % dayColors.count] }

    static func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight, monospacedDigits: Bool = false) -> UIFont {
        let base = UIFont.preferredFont(style, weight: weight)
        guard var descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        if monospacedDigits {
            descriptor = descriptor.addingAttributes([.featureSettings: [[
                UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector,
            ]]])
        }
        return UIFont(descriptor: descriptor, size: 0)
    }
}

final class JourneyShareNumberBadge: UIView {
    private let label = UILabel()

    init(diameter: CGFloat, fontSize: CGFloat, ring: UIColor? = nil) {
        super.init(frame: CGRect(x: 0, y: 0, width: diameter, height: diameter))
        layer.cornerRadius = diameter / 2
        if let ring {
            layer.borderWidth = 2
            layer.borderColor = ring.resolvedColor(with: traitCollection).cgColor
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                self.layer.borderColor = ring.resolvedColor(with: self.traitCollection).cgColor
            }
        }
        isAccessibilityElement = false
        let base = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        label.font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: fontSize) } ?? base
        label.textColor = .white
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: diameter), heightAnchor.constraint(equalToConstant: diameter),
            label.centerXAnchor.constraint(equalTo: centerXAnchor), label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func set(number: Int, color: UIColor) {
        label.text = String(number)
        backgroundColor = color
    }
}

final class JourneyShareSummaryCell: UICollectionViewCell {
    private let badge = JourneyShareNumberBadge(diameter: 28, fontSize: 15)
    private let title = UILabel()
    private let subtitle = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = JourneyShareStyle.rounded(.title3, weight: .bold)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        subtitle.font = .appPreferredFont(forTextStyle: .footnote)
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let text = UIStackView(arrangedSubviews: [title, subtitle])
        text.axis = .vertical
        let row = UIStackView(arrangedSubviews: [badge, text])
        row.alignment = .center
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.m),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(title: String, subtitle: String, day: (number: Int, color: UIColor)?) {
        self.title.text = title
        self.subtitle.text = subtitle
        badge.isHidden = day == nil
        if let day { badge.set(number: day.number, color: day.color) }
        accessibilityLabel = [title, subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

final class JourneyShareDayHeaderCell: UICollectionViewListCell {
    var onSelect: (() -> Void)?
    private let badge = JourneyShareNumberBadge(diameter: 22, fontSize: 12)
    private let title = UILabel()
    private let count = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .appPreferredFont(forTextStyle: .headline)
        title.adjustsFontForContentSizeCategory = true
        count.font = .appPreferredFont(forTextStyle: .footnote)
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .secondaryLabel
        count.setContentHuggingPriority(.required, for: .horizontal)
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right",
                                                 withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote).applying(UIImage.SymbolConfiguration(weight: .semibold))))
        chevron.tintColor = .tertiaryLabel
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [badge, title, count, chevron])
        row.alignment = .center
        row.spacing = 10
        row.setCustomSpacing(Spacing.s, after: count)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let height = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            height,
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Spacing.s),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.s),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Spacing.xs),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Spacing.xs),
        ])
        backgroundConfiguration = .clear()
        contentView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityTraits = [.button, .header]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(number: Int, color: UIColor, title: String, count: String) {
        badge.set(number: number, color: color)
        self.title.text = title
        self.count.text = count
        accessibilityLabel = [String(localized: "Day \(number)"), title, count].joined(separator: ", ")
    }

    override func accessibilityActivate() -> Bool {
        onSelect?()
        return onSelect != nil
    }

    @objc private func tapped() { onSelect?() }
}

final class JourneyShareLegCell: UICollectionViewListCell {
    private let rail = JourneyShareRailView()
    private let content = UIListContentView(configuration: UIListContentConfiguration.cell())
    private let hairline = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        hairline.backgroundColor = .separator
        content.setContentHuggingPriority(.required, for: .horizontal)
        content.setContentCompressionResistancePriority(.required, for: .horizontal)
        for child in [content, hairline] { child.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(child) }
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentView.topAnchor), content.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            hairline.leadingAnchor.constraint(equalTo: content.trailingAnchor),
            hairline.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            hairline.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)),
        ])
        accessories = [.customView(configuration: .init(customView: rail, placement: .leading()))]
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = .cardBackground
        backgroundConfiguration = background
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // List cells self-size to at least 44pt, which would make the connector as tall as a stop.
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attributes = super.preferredLayoutAttributesFitting(layoutAttributes)
        attributes.size.height = UIFontMetrics(forTextStyle: .caption1).appScaledValue(for: 28)
        return attributes
    }

    func configure(text: String?, symbol: String?) {
        var configuration = UIListContentConfiguration.cell()
        configuration.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: Spacing.m, bottom: 6, trailing: 10)
        configuration.text = text ?? " "
        configuration.textProperties.font = .appPreferredFont(forTextStyle: .caption1)
        configuration.textProperties.color = .secondaryLabel
        configuration.image = symbol.flatMap(MusubiIcon.uiImage)
        configuration.imageProperties.maximumSize = CGSize(width: 16, height: 16)
        configuration.imageProperties.reservedLayoutSize = CGSize(width: 16, height: 16)
        configuration.imageToTextPadding = 6
        content.configuration = configuration
        accessibilityLabel = text
        isAccessibilityElement = text != nil
    }
}

private final class JourneyShareRailView: UIView {
    private let line = CAShapeLayer()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 32, height: 28))
        line.lineWidth = 2
        line.lineCap = .round
        line.lineDashPattern = [0, 5]
        line.fillColor = nil
        layer.addSublayer(line)
        isAccessibilityElement = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let path = UIBezierPath()
        path.move(to: CGPoint(x: bounds.midX, y: 1))
        path.addLine(to: CGPoint(x: bounds.midX, y: bounds.height - 1))
        line.path = path.cgPath
        line.strokeColor = UIColor.iconInk.withAlphaComponent(0.22).resolvedColor(with: traitCollection).cgColor
    }
}
