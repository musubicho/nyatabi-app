import LedgerSync
import UIKit

struct GroupSuggestionConfiguration: UIContentConfiguration {
    var intent: GroupSuggestion.Intent
    var asking = false
    var onIgnore: () -> Void = {}
    var onAsk: () -> Void = {}

    func makeContentView() -> UIView & UIContentView { GroupSuggestionCardView(configuration: self) }
    func updated(for state: UIConfigurationState) -> GroupSuggestionConfiguration { self }
}

private final class GroupSuggestionCardView: UIView, UIContentView {
    private let sentence = UILabel()
    private let ignore = UIButton.capsule(.neutral)
    private let ask = UIButton.capsule(.primary)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var askWidth: NSLayoutConstraint?
    private var current: GroupSuggestionConfiguration

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let next = newValue as? GroupSuggestionConfiguration else { return }
            current = next
            apply()
        }
    }

    init(configuration: GroupSuggestionConfiguration) {
        current = configuration
        super.init(frame: .zero)
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func build() {
        let avatar = GroupAgentAvatarView(size: 22)
        avatar.accessibilityLabel = GroupPeople.agentName
        avatar.isAccessibilityElement = true
        sentence.font = .preferredFont(forTextStyle: .subheadline)
        sentence.adjustsFontForContentSizeCategory = true
        sentence.numberOfLines = 0
        sentence.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sentence.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ignore.configuration?.title = String(localized: "Ignore")
        spinner.color = .onAccent
        spinner.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        spinner.isUserInteractionEnabled = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        ask.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: ask.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: ask.centerYAnchor),
        ])
        ask.accessibilityLabel = String(localized: "groupSuggestion.ask", defaultValue: "Ask Musubi")
        ignore.accessibilityIdentifier = "group-suggestion-ignore"
        ask.accessibilityIdentifier = "group-suggestion-ask"
        for button in [ignore, ask] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        ignore.addAction(UIAction { [weak self] _ in self?.current.onIgnore() }, for: .primaryActionTriggered)
        ask.addAction(UIAction { [weak self] _ in self?.current.onAsk() }, for: .primaryActionTriggered)
        let line = UIStackView(arrangedSubviews: [avatar, sentence, ignore, ask])
        line.alignment = .center
        line.spacing = Spacing.s
        let note = label(String(localized: "Only you can see this · uses your points"), style: .caption2, color: .secondaryLabel)
        let footer = UIStackView(arrangedSubviews: [note])
        footer.isLayoutMarginsRelativeArrangement = true
        footer.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 22 + Spacing.s, bottom: 0, trailing: 0)
        let column = UIStackView(arrangedSubviews: [line, footer])
        column.axis = .vertical
        column.spacing = Spacing.xs
        column.translatesAutoresizingMaskIntoConstraints = false
        let card = UIView()
        card.backgroundColor = .cardBackground
        card.layer.cornerRadius = Spacing.radius
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        card.accessibilityIdentifier = "group-suggestion"
        card.addSubview(column)
        addSubview(card)
        let preferredWidth = card.widthAnchor.constraint(equalToConstant: 320)
        preferredWidth.priority = .required - 1
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: card.topAnchor, constant: Spacing.s),
            column.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Spacing.s),
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Spacing.m),
            column.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Spacing.s),
            card.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Spacing.l + 40),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            preferredWidth,
        ])
    }

    private func apply() {
        sentence.text = current.intent.sentence
        ask.configuration?.title = String(localized: "groupSuggestion.askShort", defaultValue: "Ask")
        askWidth?.isActive = false
        askWidth = current.asking ? ask.widthAnchor.constraint(equalToConstant: ask.intrinsicContentSize.width) : nil
        askWidth?.isActive = true
        if current.asking { ask.configuration?.title = nil }
        ask.isUserInteractionEnabled = !current.asking
        if current.asking { spinner.startAnimating() } else { spinner.stopAnimating() }
        ignore.isEnabled = !current.asking
    }

    private func label(_ text: String, style: UIFont.TextStyle, weight: UIFont.Weight? = nil, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        label.font = UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight ?? .regular))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
}
