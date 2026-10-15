import UIKit

final class AgentSettingsCell: UICollectionViewListCell {
    private let iconTile = UIView()
    private let icon = UIImageView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let value = UILabel()
    private let menuButton = UIButton(type: .custom)
    private let textStack = UIStackView()
    private let detailStack = UIStackView()
    private let rowStack = UIStackView()
    private lazy var valueMaximumWidth = value.widthAnchor.constraint(lessThanOrEqualTo: detailStack.widthAnchor, multiplier: 0.4)
    private var iconWidth: NSLayoutConstraint!
    private var iconHeight: NSLayoutConstraint!
    private var artworkWidth: NSLayoutConstraint!
    private var artworkHeight: NSLayoutConstraint!
    private var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        icon.contentMode = .scaleAspectFit
        icon.isAccessibilityElement = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconTile.layer.cornerCurve = .continuous
        iconTile.addSubview(icon)
        for label in [title, subtitle, value] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
        }
        title.textColor = .label
        subtitle.textColor = .secondaryLabel
        value.textColor = .secondaryLabel
        value.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.addArrangedSubview(title)
        textStack.addArrangedSubview(subtitle)
        detailStack.spacing = Spacing.s
        detailStack.addArrangedSubview(textStack)
        detailStack.addArrangedSubview(value)
        rowStack.alignment = .center
        rowStack.spacing = Spacing.m
        rowStack.addArrangedSubview(iconTile)
        rowStack.addArrangedSubview(detailStack)
        let stack = UIStackView(arrangedSubviews: [rowStack])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.addAction(UIAction { [weak self] _ in self?.action?() }, for: .primaryActionTriggered)
        menuButton.addAction(UIAction { [weak self] _ in self?.isHighlighted = true }, for: .touchDown)
        menuButton.addAction(UIAction { [weak self] _ in self?.isHighlighted = false }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        contentView.addSubview(menuButton)
        let margins = contentView.layoutMarginsGuide
        iconWidth = iconTile.widthAnchor.constraint(equalToConstant: 32)
        iconHeight = iconTile.heightAnchor.constraint(equalToConstant: 32)
        artworkWidth = icon.widthAnchor.constraint(equalToConstant: 24)
        artworkHeight = icon.heightAnchor.constraint(equalToConstant: 24)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
            iconWidth, iconHeight, artworkWidth, artworkHeight,
            icon.centerXAnchor.constraint(equalTo: iconTile.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconTile.centerYAnchor),
            menuButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            menuButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            menuButton.topAnchor.constraint(equalTo: contentView.topAnchor),
            menuButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: AgentSettingsCell, _: UITraitCollection) in cell.updateTypography() }
        updateTypography()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(_ row: AgentSettingsViewController.Row, control: UIView?, action: @escaping () -> Void) {
        title.text = row.title
        subtitle.text = row.subtitle
        subtitle.isHidden = row.subtitle?.isEmpty != false
        value.text = row.value
        value.isHidden = row.value?.isEmpty != false
        title.textColor = row.isError ? .systemRed : .label
        icon.image = row.image ?? row.symbol.flatMap { MusubiIcon.uiImage(for: $0) }
        iconTile.isHidden = icon.image == nil
        iconWidth.constant = 32
        iconHeight.constant = 32
        artworkWidth.constant = row.symbol == nil ? 32 : 24
        artworkHeight.constant = artworkWidth.constant
        iconTile.backgroundColor = row.symbol == nil ? .clear : UIColor.iconInk.withAlphaComponent(0.06)
        iconTile.layer.cornerRadius = row.symbol == nil ? 0 : Spacing.s
        var accessories: [UICellAccessory] = []
        if let control {
            accessories.append(.customView(configuration: .init(customView: control, placement: .trailing())))
        } else if row.disclosure {
            accessories.append(.disclosureIndicator())
        }
        self.accessories = accessories
        menuButton.menu = row.menu
        menuButton.showsMenuAsPrimaryAction = row.menu != nil
        let interactive = row.disclosure || row.menu != nil
        menuButton.isHidden = !interactive
        menuButton.isEnabled = row.enabled
        let label = [row.title, row.subtitle, row.value].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
        menuButton.accessibilityLabel = label
        menuButton.accessibilityIdentifier = row.identifier
        isAccessibilityElement = false
        for label in [title, subtitle, value] { label.isAccessibilityElement = !interactive }
        title.accessibilityIdentifier = interactive ? nil : row.identifier
        self.action = row.menu == nil ? action : nil
        contentView.alpha = row.enabled ? 1 : 0.45
        setNeedsUpdateConfiguration()
        updateTypography()
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
        if !state.isSelected && !state.isHighlighted { background.backgroundColor = .cardBackground }
        backgroundConfiguration = background
        menuButton.isSelected = state.isSelected
        menuButton.accessibilityTraits = state.isSelected ? [.button, .selected] : .button
    }

    private func updateTypography() {
        let titleFont = UIFont.appPreferredFont(forTextStyle: .body)
        title.font = .systemFont(ofSize: titleFont.pointSize, weight: .medium)
        subtitle.font = .appPreferredFont(forTextStyle: .footnote)
        value.font = UIFontMetrics(forTextStyle: .body).appScaledFont(for: .monospacedDigitSystemFont(ofSize: 17, weight: .regular))
        let accessible = traitCollection.preferredContentSizeCategory >= .extraExtraLarge
        detailStack.axis = accessible ? .vertical : .horizontal
        detailStack.alignment = accessible ? .leading : .center
        rowStack.alignment = accessible ? .top : .center
        value.textAlignment = accessible ? .natural : .right
        title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        valueMaximumWidth.isActive = !accessible
    }
}
