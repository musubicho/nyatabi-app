import LedgerPersistence
import UIKit

struct ChoiceDateCardConfiguration: UIContentConfiguration {
    var phase: ChoiceCard.Phase
    var context: String?
    var days: [ChoiceCard.Day]
    var enabled = true
    var onPick: @MainActor (String) -> Void
    var onOther: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ChoiceDateCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ChoiceDateCardConfiguration { self }
}

final class ChoiceDateCardContentView: ChatCardContentView<ChoiceDateCardConfiguration> {
    private let header = ChoiceHeaderView()
    private let scroll = UIScrollView()
    private let blocks = UIStackView()
    private let footer = UIStackView()

    override init(configuration: ChoiceDateCardConfiguration) {
        super.init(configuration: configuration)
        blocks.spacing = Spacing.s
        blocks.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        scroll.addSubview(blocks)
        NSLayoutConstraint.activate([
            blocks.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            blocks.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            blocks.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            blocks.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            blocks.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        footer.axis = .vertical
        for view in [header, scroll, footer] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        blocks.arrangedSubviews.forEach { $0.removeFromSuperview() }
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.phase {
        case .pending(let choice):
            header.show(symbol: "calendar", title: choice.question, subtitle: current.context)
            for day in current.days { blocks.addArrangedSubview(block(day)) }
            scroll.isHidden = false
            let other = UIButton.capsule(.neutral)
            other.configuration?.title = String(localized: "Other Date…")
            other.accessibilityIdentifier = "choice-date-other"
            other.isEnabled = current.enabled
            other.addAction(UIAction { [weak self] _ in self?.current.onOther() }, for: .primaryActionTriggered)
            footer.addArrangedSubview(ChatCardParts.trailing([other]))
            footer.isHidden = false
        case .answered(_, let chosen):
            header.show(symbol: nil, title: chosen.label, subtitle: current.days.first { chosen.values.contains($0.date) }?.top)
            scroll.isHidden = true
            footer.isHidden = true
        case .dismissed(let question):
            header.showLapsed(question)
            scroll.isHidden = true
            footer.isHidden = true
        }
        resizeCell()
    }

    private func block(_ day: ChoiceCard.Day) -> UIView {
        let today = day.isToday
        let date = DayFormat.date(day.date)
        let labels = [day.top ?? " ", DayFormat.monthDay(day.date) ?? day.date, date?.formatted(.dateTime.weekday(.abbreviated)) ?? ""].enumerated().map { index, text in
            let label = UILabel()
            label.text = text
            label.textAlignment = .center
            label.font = index == 1 ? .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .body).pointSize, weight: .semibold).rounded().monospacedDigits()
                : .appPreferredFont(forTextStyle: .caption2)
            label.textColor = today ? .onAccent : index == 1 ? .label : .secondaryLabel
            return label
        }
        let stack = UIStackView(arrangedSubviews: labels)
        stack.axis = .vertical
        stack.spacing = 2
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        let control = ChoiceRowControl(content: stack, vertical: Spacing.s, horizontal: Spacing.s) { [weak self] in self?.current.onPick(day.date) }
        control.backgroundColor = today ? .tintColor : UIColor.iconInk.withAlphaComponent(0.06)
        control.layer.cornerRadius = Spacing.m
        control.layer.cornerCurve = .continuous
        control.widthAnchor.constraint(greaterThanOrEqualToConstant: 68).isActive = true
        control.isEnabled = current.enabled
        control.accessibilityLabel = labels.compactMap(\.text).filter { $0 != " " }.joined(separator: ", ")
        control.accessibilityTraits = .button
        control.accessibilityIdentifier = "choice-date-" + day.date
        return control
    }
}

private extension UIFont {
    func rounded() -> UIFont {
        fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: pointSize) } ?? self
    }

    func monospacedDigits() -> UIFont {
        UIFont(descriptor: fontDescriptor.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                                                                                 UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]]), size: pointSize)
    }
}
