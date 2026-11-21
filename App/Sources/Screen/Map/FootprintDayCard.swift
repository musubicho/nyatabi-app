import UIKit

final class FootprintDayCard: UIView {
    enum Trailing {
        case text(String)
        case menu(String, UIMenu?)
    }

    struct Neighbour {
        var label: String
        var action: () -> Void
    }

    struct Content {
        var title: String
        var detail: String?
        var trailing: Trailing?
        var playing = false
        var previous: Neighbour?
        var next: Neighbour?
    }

    var onPlay: () -> Void = {}
    private let playButton = UIButton.capsule(.primary, small: false)
    private let title = UILabel()
    private let detail = UILabel()
    private let trailingLabel = UILabel()
    private let trailingButton = UIButton.capsule(.neutral)
    private let previousButton = UIButton(type: .custom)
    private let nextButton = UIButton(type: .custom)
    private let neighbours = UIStackView()

    init(timeline: UIView) {
        super.init(frame: .zero)
        backgroundColor = .cardBackground
        layer.cornerRadius = 24
        layer.cornerCurve = .continuous
        playButton.configuration?.contentInsets = .zero
        playButton.accessibilityIdentifier = "footprint-replay-play"
        playButton.addAction(UIAction { [weak self] _ in self?.onPlay() }, for: .primaryActionTriggered)
        NSLayoutConstraint.activate([playButton.widthAnchor.constraint(equalToConstant: 34), playButton.heightAnchor.constraint(equalToConstant: 34)])
        title.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedDigitSystemFont(ofSize: 15, weight: .medium))
        title.adjustsFontForContentSizeCategory = true
        detail.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        trailingLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        trailingLabel.textColor = .secondaryLabel
        trailingButton.showsMenuAsPrimaryAction = true
        trailingButton.accessibilityIdentifier = "footprint-segment-correction"
        previousButton.accessibilityIdentifier = "footprint-segment-previous"
        nextButton.accessibilityIdentifier = "footprint-segment-next"
        for button in [previousButton, nextButton] {
            button.contentHorizontalAlignment = .leading
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = UIStackView(arrangedSubviews: [title, detail])
        labels.axis = .vertical
        labels.spacing = 1
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [playButton, trailingLabel, trailingButton] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let top = UIStackView(arrangedSubviews: [playButton, labels, trailingLabel, trailingButton])
        top.alignment = .center
        top.spacing = Spacing.m
        neighbours.addArrangedSubview(previousButton)
        neighbours.addArrangedSubview(nextButton)
        neighbours.spacing = Spacing.l
        neighbours.distribution = .fillEqually
        let column = UIStackView(arrangedSubviews: [top, neighbours, timeline])
        column.axis = .vertical
        column.spacing = Spacing.m
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.m), column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.m),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
        accessibilityIdentifier = "footprint-day-card"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ content: Content) {
        title.text = content.title
        detail.text = content.detail
        detail.isHidden = content.detail == nil
        playButton.configuration?.image = UIImage(systemName: content.playing ? "pause.fill" : "play.fill",
                                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        playButton.accessibilityLabel = content.playing ? String(localized: "Pause") : String(localized: "Replay")
        switch content.trailing {
        case .text(let text):
            trailingLabel.text = text
            trailingLabel.isHidden = false
            trailingButton.isHidden = true
        case .menu(let text, let menu):
            trailingButton.configuration?.title = text
            trailingButton.configuration?.image = menu == nil ? nil : UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
            trailingButton.configuration?.imagePlacement = .trailing
            trailingButton.configuration?.imagePadding = Spacing.xs
            trailingButton.menu = menu
            trailingButton.isHidden = false
            trailingLabel.isHidden = true
        case nil:
            trailingLabel.isHidden = true
            trailingButton.isHidden = true
        }
        bind(previousButton, String(localized: "Before"), content.previous)
        bind(nextButton, String(localized: "After"), content.next)
        neighbours.isHidden = content.previous == nil && content.next == nil
    }

    private func bind(_ button: UIButton, _ lead: String, _ neighbour: Neighbour?) {
        button.removeTarget(nil, action: nil, for: .allEvents)
        button.alpha = neighbour == nil ? 0 : 1
        button.isEnabled = neighbour != nil
        guard let neighbour else { return }
        let font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13))
        let text = NSMutableAttributedString(string: lead + " ", attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
        text.append(NSAttributedString(string: neighbour.label, attributes: [.font: font.withWeight(.medium), .foregroundColor: UIColor.label]))
        button.setAttributedTitle(text, for: .normal)
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.accessibilityLabel = lead + " " + neighbour.label
        button.addAction(UIAction { _ in neighbour.action() }, for: .primaryActionTriggered)
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont.systemFont(ofSize: pointSize, weight: weight)
    }
}
