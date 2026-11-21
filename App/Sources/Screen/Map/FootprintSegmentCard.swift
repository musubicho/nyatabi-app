import UIKit

final class FootprintSegmentCard: UIView {
    struct Content {
        var title: String
        var detail: String
        var correction: String?
        var menu: UIMenu?
        var previous: (() -> Void)?
        var next: (() -> Void)?
    }

    private let title = UILabel()
    private let detail = UILabel()
    private let correction = UIButton.capsule(.tint)
    private let previousButton = UIButton.capsule(.neutral)
    private let nextButton = UIButton.capsule(.neutral)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .cardBackground
        layer.cornerRadius = Spacing.radius
        layer.cornerCurve = .continuous
        title.font = .appPreferredFont(forTextStyle: .body).withMediumWeight
        title.adjustsFontForContentSizeCategory = true
        detail.font = .monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 2
        correction.showsMenuAsPrimaryAction = true
        correction.accessibilityIdentifier = "footprint-segment-correction"
        for (button, symbol, label) in [(previousButton, "chevron.left", String(localized: "Previous")), (nextButton, "chevron.right", String(localized: "Next"))] {
            button.configuration?.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            button.accessibilityLabel = label
        }
        let labels = UIStackView(arrangedSubviews: [title, detail])
        labels.axis = .vertical
        labels.spacing = 2
        let row = UIStackView(arrangedSubviews: [labels, correction, previousButton, nextButton])
        row.alignment = .center
        row.spacing = Spacing.s
        row.setCustomSpacing(Spacing.m, after: labels)
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for button in [correction, previousButton, nextButton] { button.setContentHuggingPriority(.required, for: .horizontal) }
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.m), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.m),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.m),
        ])
        accessibilityIdentifier = "footprint-segment-card"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ content: Content) {
        title.text = content.title
        detail.text = content.detail
        correction.isHidden = content.correction == nil
        correction.configuration?.title = content.correction
        correction.configuration?.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        correction.configuration?.imagePlacement = .trailing
        correction.configuration?.imagePadding = Spacing.xs
        correction.menu = content.menu
        bind(previousButton, content.previous)
        bind(nextButton, content.next)
    }

    private func bind(_ button: UIButton, _ action: (() -> Void)?) {
        button.removeTarget(nil, action: nil, for: .allEvents)
        button.isEnabled = action != nil
        guard let action else { return }
        button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
    }
}

private extension UIFont {
    var withMediumWeight: UIFont {
        UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: pointSize, weight: .medium))
    }
}
