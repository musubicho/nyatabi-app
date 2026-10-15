import UIKit

final class SettingsHeroProfileButton: UIButton {
    private let avatar = UIImageView()
    private let name = UILabel()
    private let status = UILabel()
    private let dot = UIView()
    private let content: UIStackView

    override init(frame: CGRect) {
        let labels = UIStackView(arrangedSubviews: [name])
        labels.axis = .vertical
        labels.spacing = 4
        let statusRow = UIStackView(arrangedSubviews: [dot, status])
        statusRow.alignment = .center
        statusRow.spacing = 5
        labels.addArrangedSubview(statusRow)
        let chevron = UIImageView(image: MusubiIcon.glyph(for: "chevron.right", side: 12))
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
        content = UIStackView(arrangedSubviews: [avatar, labels, chevron])
        super.init(frame: frame)
        avatar.contentMode = .scaleAspectFit
        dot.backgroundColor = .matcha
        dot.layer.cornerRadius = 3
        content.alignment = .center
        content.spacing = 13
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        for label in [name, status] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        status.textColor = .secondaryLabel
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 54),
            avatar.heightAnchor.constraint(equalToConstant: 54),
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
            chevron.widthAnchor.constraint(equalToConstant: 12),
            chevron.heightAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 54),
        ])
        accessibilityIdentifier = "settings-profile"
        isAccessibilityElement = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: SettingsHeroProfileButton, _: UITraitCollection) in button.updateFonts() }
        updateFonts()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool { didSet { content.alpha = isHighlighted ? 0.55 : 1 } }

    func configure(name: String, status: String, avatar: UIImage?, signedIn: Bool, enabled: Bool) {
        self.name.text = name
        self.status.text = status
        self.avatar.image = avatar
        dot.isHidden = !signedIn
        isEnabled = enabled
        alpha = enabled ? 1 : 0.45
        accessibilityLabel = String(localized: "Profile, \(name)") + ", " + status
    }

    private func updateFonts() {
        name.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .title3).pointSize, weight: .semibold)
        status.font = .appPreferredFont(forTextStyle: .footnote)
    }
}

final class SettingsHeroSummaryButton: UIButton {
    struct Content {
        var caption = ""
        var value = ""
        var action = ""
        var identifier = ""
        var enabled = true
        var loading = false
    }

    private let caption = UILabel()
    private let value = UILabel()
    private let action = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let content: UIStackView

    override init(frame: CGRect) {
        let valueRow = UIStackView(arrangedSubviews: [value, spinner])
        valueRow.alignment = .center
        valueRow.spacing = Spacing.s
        content = UIStackView(arrangedSubviews: [caption, valueRow, action])
        super.init(frame: frame)
        content.axis = .vertical
        content.alignment = .fill
        content.spacing = 5
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        for label in [caption, value, action] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        caption.textColor = .secondaryLabel
        action.textColor = .accent
        spinner.hidesWhenStopped = true
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            heightAnchor.constraint(greaterThanOrEqualTo: content.heightAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 66),
        ])
        isAccessibilityElement = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: SettingsHeroSummaryButton, _: UITraitCollection) in button.updateFonts() }
        updateFonts()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool { didSet { content.alpha = isHighlighted ? 0.55 : 1 } }

    func configure(_ state: Content) {
        caption.text = state.caption
        value.text = state.value
        action.text = state.action + (state.enabled && !state.loading ? " ›" : "")
        action.textColor = state.enabled ? .accent : .secondaryLabel
        isEnabled = state.enabled
        if state.loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        accessibilityIdentifier = state.identifier
        accessibilityLabel = [state.caption, state.value, state.action].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func updateFonts() {
        caption.font = .appPreferredFont(forTextStyle: .caption1)
        value.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .title3).pointSize, weight: .semibold)
        action.font = .appPreferredFont(forTextStyle: .caption1)
    }
}
