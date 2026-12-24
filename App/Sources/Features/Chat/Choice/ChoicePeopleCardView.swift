import LedgerPersistence
import UIKit

struct ChoicePeopleCardConfiguration: UIContentConfiguration {
    struct Person: Equatable {
        let id: String
        let name: String
        let avatar: String?
    }

    var phase: ChoiceCard.Phase
    var people: [Person]
    var selected: Set<String>
    var me: String?
    var enabled = true
    var onToggle: @MainActor (String) -> Void
    var onJustMe: @MainActor () -> Void
    var onDone: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ChoicePeopleCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ChoicePeopleCardConfiguration { self }
}

final class ChoicePeopleCardContentView: ChatCardContentView<ChoicePeopleCardConfiguration> {
    private let header = ChoiceHeaderView()
    private let chips = ChoiceFlowView()
    private let footer = UIStackView()

    override init(configuration: ChoicePeopleCardConfiguration) {
        super.init(configuration: configuration)
        footer.axis = .vertical
        for view in [header, chips, footer] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.phase {
        case .pending(let choice):
            header.show(symbol: "person.2", title: choice.question, subtitle: String(localized: "Choose one or more"))
            chips.set(current.people.map(chip))
            chips.isHidden = false
            var buttons: [UIButton] = []
            if let me = current.me, current.people.contains(where: { $0.id == me }) {
                let alone = UIButton.capsule(.neutral)
                alone.configuration?.title = String(localized: "Just Me")
                alone.accessibilityIdentifier = "choice-people-me"
                alone.addAction(UIAction { [weak self] _ in self?.current.onJustMe() }, for: .primaryActionTriggered)
                buttons.append(alone)
            }
            let done = UIButton.capsule(.primary)
            done.configuration?.title = String(localized: "Done · \(current.selected.count) People")
            done.accessibilityIdentifier = "choice-people-done"
            done.addAction(UIAction { [weak self] _ in self?.current.onDone() }, for: .primaryActionTriggered)
            buttons.append(done)
            buttons.forEach { $0.isEnabled = current.enabled }
            done.isEnabled = current.enabled && !current.selected.isEmpty
            footer.addArrangedSubview(ChatCardParts.trailing(buttons))
            footer.isHidden = false
        case .answered(_, let chosen):
            header.show(symbol: nil, title: chosen.label, subtitle: String(localized: "\(chosen.values.count) people"))
            chips.isHidden = true
            footer.isHidden = true
        case .dismissed(let question):
            header.showLapsed(question)
            chips.isHidden = true
            footer.isHidden = true
        }
        resizeCell()
    }

    private func chip(_ person: ChoicePeopleCardConfiguration.Person) -> UIView {
        let on = current.selected.contains(person.id)
        let avatar = HeroAvatarDisc(name: person.name, avatar: person.avatar)
        avatar.layer.borderWidth = 0
        let name = UILabel()
        name.text = person.name
        name.font = .preferredFont(.subheadline, weight: .medium)
        name.textColor = on ? .tintColor : .label
        let check = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small)
            .applying(UIImage.SymbolConfiguration(weight: .bold))))
        check.tintColor = .tintColor
        check.isHidden = !on
        let line = UIStackView(arrangedSubviews: [avatar, name, check])
        line.spacing = Spacing.s - 2
        line.alignment = .center
        line.isUserInteractionEnabled = false
        let control = ChoiceRowControl(content: line, vertical: 4, horizontal: Spacing.m) { [weak self] in self?.current.onToggle(person.id) }
        control.backgroundColor = on ? UIColor.tintColor.withAlphaComponent(0.1) : UIColor.iconInk.withAlphaComponent(0.06)
        control.layer.cornerRadius = 18
        control.layer.cornerCurve = .continuous
        control.isEnabled = current.enabled
        control.accessibilityLabel = person.name
        control.accessibilityTraits = on ? [.button, .selected] : .button
        control.accessibilityIdentifier = "choice-person-" + person.id
        return control
    }
}

// Lays chips out left to right and wraps; its height follows the width it is given.
final class ChoiceFlowView: UIView {
    private var items: [UIView] = []
    private var measuredWidth: CGFloat = 0

    func set(_ views: [UIView]) {
        items.forEach { $0.removeFromSuperview() }
        items = views
        views.forEach(addSubview)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: arrange(width: bounds.width, apply: false))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = arrange(width: bounds.width, apply: true)
        if abs(measuredWidth - bounds.width) > 0.5 {
            measuredWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }

    private func arrange(width: CGFloat, apply: Bool) -> CGFloat {
        guard width > 0 else { return 36 }
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for item in items {
            let size = item.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let fitted = CGSize(width: min(size.width, width), height: size.height)
            if x > 0, x + fitted.width > width {
                x = 0
                y += row + Spacing.s
                row = 0
            }
            if apply { item.frame = CGRect(origin: CGPoint(x: x, y: y), size: fitted) }
            x += fitted.width + Spacing.s
            row = max(row, fitted.height)
        }
        return y + row
    }
}
