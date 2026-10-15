import UIKit

struct GroupAgentCardConfiguration: UIContentConfiguration {
    var card: UIContentConfiguration
    var showsSender = true
    var invocation: String?
    var interactive = true

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { GroupAgentCardView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> GroupAgentCardConfiguration { self }
}

final class GroupAgentCardView: UIView, UIContentView {
    private let avatar = GroupAgentAvatarView(size: 32)
    private let name = UILabel()
    private let slot = UIView()
    private let invocation = UILabel()
    private var inner: (UIView & UIContentView)?
    private var current: GroupAgentCardConfiguration

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let next = newValue as? GroupAgentCardConfiguration else { return }
            current = next
            apply()
        }
    }

    var card: UIView? { inner }

    init(configuration: GroupAgentCardConfiguration) {
        current = configuration
        super.init(frame: .zero)
        name.text = GroupPeople.agentName
        for label in [name, invocation] {
            label.textColor = .secondaryLabel
            label.adjustsFontForContentSizeCategory = true
        }
        name.font = .preferredFont(forTextStyle: .caption1)
        invocation.font = .preferredFont(forTextStyle: .caption2)
        invocation.numberOfLines = 0
        invocation.accessibilityIdentifier = "group-agent-invocation"
        let footRow = UIStackView(arrangedSubviews: [invocation])
        footRow.isLayoutMarginsRelativeArrangement = true
        footRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0)
        let column = UIStackView(arrangedSubviews: [name, slot, footRow])
        column.axis = .vertical
        column.spacing = 0
        let row = UIStackView(arrangedSubviews: [avatar, column])
        row.alignment = .top
        row.spacing = Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
        ])
        accessibilityIdentifier = "group-agent-card"
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func systemLayoutSizeFitting(_ target: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        UIView.performWithoutAnimation {
            if abs(bounds.width - target.width) > 0.5 { bounds.size.width = target.width }
            layoutIfNeeded()
        }
        return super.systemLayoutSizeFitting(CGSize(width: target.width, height: 0), withHorizontalFittingPriority: horizontal, verticalFittingPriority: vertical)
    }

    private func apply() {
        name.isHidden = !current.showsSender
        avatar.alpha = current.showsSender ? 1 : 0
        invocation.text = current.invocation
        invocation.superview?.isHidden = current.invocation == nil
        if let inner, type(of: inner.configuration) == type(of: current.card) {
            inner.configuration = current.card
        } else {
            inner?.removeFromSuperview()
            let view = current.card.makeContentView()
            view.preservesSuperviewLayoutMargins = false
            view.insetsLayoutMarginsFromSafeArea = false
            view.directionalLayoutMargins = .zero
            view.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: slot.topAnchor),
                view.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
            ])
            inner = view
        }
        inner?.isUserInteractionEnabled = current.interactive
    }
}
