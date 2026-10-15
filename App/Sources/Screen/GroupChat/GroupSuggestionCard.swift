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
        let name = label(GroupPeople.agentName, style: .footnote, weight: .semibold, color: .label)
        let privacy = label(String(localized: "· Only you can see this"), style: .caption1, color: .secondaryLabel)
        let header = UIStackView(arrangedSubviews: [GroupAgentAvatarView(size: 22), name, privacy, UIView()])
        header.alignment = .center
        header.spacing = Spacing.s
        header.setCustomSpacing(Spacing.xs, after: name)
        sentence.font = .preferredFont(forTextStyle: .subheadline)
        sentence.adjustsFontForContentSizeCategory = true
        sentence.numberOfLines = 0
        ignore.configuration?.title = String(localized: "Ignore")
        ask.configuration?.title = String(localized: "groupSuggestion.ask", defaultValue: "Ask Musubi")
        ignore.accessibilityIdentifier = "group-suggestion-ignore"
        ask.accessibilityIdentifier = "group-suggestion-ask"
        ask.configuration?.imagePadding = Spacing.xs
        ignore.addAction(UIAction { [weak self] _ in self?.current.onIgnore() }, for: .primaryActionTriggered)
        ask.addAction(UIAction { [weak self] _ in self?.current.onAsk() }, for: .primaryActionTriggered)
        let buttons = UIStackView(arrangedSubviews: [UIView(), ignore, ask])
        buttons.spacing = Spacing.s
        let cost = label(String(localized: "Uses your points"), style: .caption2, color: .secondaryLabel)
        let column = UIStackView(arrangedSubviews: [header, sentence, buttons, cost])
        column.axis = .vertical
        column.spacing = Spacing.s + 2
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
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: card.topAnchor, constant: Spacing.m),
            column.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Spacing.m),
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Spacing.m + 2),
            column.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -(Spacing.m + 2)),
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
        ask.configuration?.showsActivityIndicator = current.asking
        ask.isEnabled = !current.asking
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
