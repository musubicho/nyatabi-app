import UIKit

final class PaywallBar: UIStackView {
    let buy = UIButton(configuration: .prominentGlass())
    let restore = UIButton(type: .system)
    let retry = UIButton(type: .system)
    let details = UIStackView()
    private let notice = PaywallViews.label(nil, style: .footnote, color: .secondaryLabel)
    private let terms = PaywallViews.label(nil, style: .caption2, color: .secondaryLabel)
    private let links = UIStackView()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.s
        backgroundColor = .pageBackground
        isLayoutMarginsRelativeArrangement = true
        layoutMargins = UIEdgeInsets(top: Spacing.m, left: Spacing.l, bottom: Spacing.s, right: Spacing.l)
        notice.textAlignment = .center
        terms.textAlignment = .center
        buy.configuration?.buttonSize = .large
        buy.configuration?.titleLineBreakMode = .byWordWrapping
        buy.accessibilityIdentifier = "paywall-buy"
        buy.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        retry.setTitle(String(localized: "Retry"), for: .normal)
        retry.titleLabel?.font = .appPreferredFont(forTextStyle: .footnote)
        retry.titleLabel?.adjustsFontForContentSizeCategory = true
        let retryHeight = retry.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        retryHeight.priority = .defaultHigh
        retryHeight.isActive = true
        retry.accessibilityIdentifier = "paywall-retry"
        restore.setTitle(String(localized: "Restore Purchases"), for: .normal)
        restore.accessibilityIdentifier = "paywall-restore"
        let legal: [(String, URL)] = [(String(localized: "Terms of Use"), PaywallLinks.terms), (String(localized: "Privacy Policy"), PaywallLinks.privacy)]
        links.addArrangedSubview(restore)
        for (title, url) in legal {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.addAction(UIAction { _ in UIApplication.shared.open(url) }, for: .primaryActionTriggered)
            links.addArrangedSubview(button)
        }
        links.distribution = .fillEqually
        links.spacing = Spacing.s
        for button in links.arrangedSubviews.compactMap({ $0 as? UIButton }) {
            button.titleLabel?.font = .appPreferredFont(forTextStyle: .caption1)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.titleLabel?.numberOfLines = 0
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        }
        details.axis = .vertical
        details.spacing = Spacing.s
        [terms, links].forEach(details.addArrangedSubview)
        [notice, retry, buy, details].forEach(addArrangedSubview)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func keepDetailsInBar(_ keep: Bool) {
        if keep, details.superview !== self { addArrangedSubview(details) }
        if !keep, details.superview === self { details.removeFromSuperview() }
    }

    func show(title: String, busy: Bool, enabled: Bool, terms: String?, notice: PaywallNotice?, canRetry: Bool) {
        buy.configuration?.title = title
        buy.configuration?.showsActivityIndicator = busy
        buy.accessibilityLabel = title
        buy.isEnabled = enabled && !busy
        restore.isEnabled = !busy
        retry.isEnabled = !busy
        self.terms.text = terms
        self.terms.isHidden = terms == nil
        self.notice.text = notice?.text
        self.notice.textColor = notice?.isError == true ? .systemRed : .secondaryLabel
        self.notice.isHidden = notice == nil
        retry.isHidden = !canRetry
        links.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
    }
}
