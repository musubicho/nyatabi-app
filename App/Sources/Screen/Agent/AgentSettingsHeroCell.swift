import UIKit

final class AgentSettingsHeroCell: UICollectionViewListCell {
    struct Content {
        var name = ""
        var avatar: UIImage?
        var status = ""
        var signedIn = false
        var enabled = true
        var showsSignIn = false
        var plan = SettingsHeroSummaryButton.Content()
        var service = SettingsHeroSummaryButton.Content()
        var error: String?
        var errorDetail: String?
        var retrying = false
    }

    private let profile = SettingsHeroProfileButton()
    private let plan = SettingsHeroSummaryButton()
    private let service = SettingsHeroSummaryButton()
    private let signIn = UIButton(configuration: .prominentGlass())
    private let error = UILabel()
    private let errorDetail = UILabel()
    private let retry = UIButton(configuration: .plain())
    private let columnRule = UIView()
    private let columns = UIStackView()
    private let notice = UIStackView()
    private lazy var columnRuleWidth = columnRule.widthAnchor.constraint(equalToConstant: 1)
    private lazy var columnRuleHeight = columnRule.heightAnchor.constraint(equalToConstant: 1)
    private var onOpen: ((AgentSettingsViewController.Item) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        accessibilityIdentifier = "settings-hero"
        let rule = UIView()
        rule.backgroundColor = UIColor.label.withAlphaComponent(0.08)
        columnRule.backgroundColor = rule.backgroundColor
        columns.addArrangedSubview(plan)
        columns.addArrangedSubview(columnRule)
        columns.addArrangedSubview(service)
        columns.spacing = 20
        let content = UIStackView(arrangedSubviews: [profile, rule, columns, notice, signIn])
        content.axis = .vertical
        content.spacing = 20
        content.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(content)
        let inset: CGFloat = 20
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: inset),
            content.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -inset),
            content.topAnchor.constraint(equalTo: contentView.topAnchor, constant: inset),
            content.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -inset),
            rule.heightAnchor.constraint(equalToConstant: 1),
            plan.widthAnchor.constraint(equalTo: service.widthAnchor),
            signIn.heightAnchor.constraint(greaterThanOrEqualToConstant: 46),
        ])
        signIn.configuration?.title = String(localized: "Sign In to \(Brand.name)")
        signIn.configuration?.buttonSize = .large
        signIn.titleLabel?.numberOfLines = 0
        signIn.titleLabel?.adjustsFontForContentSizeCategory = true
        signIn.accessibilityIdentifier = "settings-login"
        profile.addAction(UIAction { [weak self] _ in self?.onOpen?(.profile) }, for: .primaryActionTriggered)
        plan.addAction(UIAction { [weak self] _ in self?.onOpen?(.pro) }, for: .primaryActionTriggered)
        service.addAction(UIAction { [weak self] _ in self?.onOpen?(.heroCloud) }, for: .primaryActionTriggered)
        signIn.addAction(UIAction { [weak self] _ in self?.onOpen?(.login) }, for: .primaryActionTriggered)
        setUpNotice()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (cell: AgentSettingsHeroCell, _: UITraitCollection) in cell.updateColumns() }
        updateColumns()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(_ content: Content, onOpen: @escaping (AgentSettingsViewController.Item) -> Void) {
        self.onOpen = onOpen
        profile.configure(name: content.name, status: content.status, avatar: content.avatar, signedIn: content.signedIn, enabled: content.enabled)
        plan.configure(content.plan)
        service.configure(content.service)
        signIn.isHidden = !content.showsSignIn
        signIn.isEnabled = content.enabled
        error.text = content.error
        errorDetail.text = content.errorDetail
        errorDetail.isHidden = content.errorDetail?.isEmpty != false
        notice.isHidden = content.error == nil
        retry.isEnabled = !content.retrying
        retry.configuration?.showsActivityIndicator = content.retrying
        setNeedsUpdateConfiguration()
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
        if !state.isSelected && !state.isHighlighted { background.backgroundColor = .cardBackground }
        background.cornerRadius = 26
        backgroundConfiguration = background
    }

    private func setUpNotice() {
        error.font = .appPreferredFont(forTextStyle: .subheadline)
        error.textColor = .systemRed
        error.accessibilityIdentifier = "billing-refresh-error"
        errorDetail.font = .appPreferredFont(forTextStyle: .footnote)
        errorDetail.textColor = .secondaryLabel
        for label in [error, errorDetail] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        retry.configuration?.title = String(localized: "Retry")
        retry.configuration?.contentInsets = .zero
        retry.configuration?.imagePadding = Spacing.s
        retry.configuration?.imagePlacement = .trailing
        retry.contentHorizontalAlignment = .leading
        retry.accessibilityIdentifier = "billing-retry"
        retry.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        retry.addAction(UIAction { [weak self] _ in self?.onOpen?(.retry) }, for: .primaryActionTriggered)
        notice.axis = .vertical
        notice.spacing = Spacing.s
        notice.addArrangedSubview(error)
        notice.addArrangedSubview(errorDetail)
        notice.addArrangedSubview(retry)
    }

    private func updateColumns() {
        let stacked = traitCollection.preferredContentSizeCategory >= .extraExtraLarge
        columnRuleWidth.isActive = false
        columnRuleHeight.isActive = false
        columns.axis = stacked ? .vertical : .horizontal
        if stacked { columnRuleHeight.isActive = true } else { columnRuleWidth.isActive = true }
    }
}
