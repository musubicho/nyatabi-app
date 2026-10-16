import UIKit

final class GroupMentionMenu: UIView {
    private static let rowHeight: CGFloat = 48
    private static let avatarSide: CGFloat = 26
    private static let inset: CGFloat = 6

    var onChoose: (GroupPeople.Mention) -> Void = { _ in }
    private(set) var mentions: [GroupPeople.Mention] = []
    private let container = UIVisualEffectView(effect: UIGlassContainerEffect())
    private let surface = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        surface.cornerConfiguration = .uniformCorners(radius: .fixed(Self.rowHeight / 2 + Self.inset))
        stack.axis = .vertical
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Self.inset, leading: Self.inset, bottom: Self.inset, trailing: Self.inset)
        for view in [container, surface, stack] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(container)
        container.contentView.addSubview(surface)
        surface.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: container.contentView.topAnchor),
            surface.bottomAnchor.constraint(equalTo: container.contentView.bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: container.contentView.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: container.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: surface.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor),
        ])
        isHidden = true
        accessibilityIdentifier = "group-mention-menu"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ mentions: [GroupPeople.Mention], query: String, people: GroupPeople) {
        let appearing = isHidden && !mentions.isEmpty
        self.mentions = mentions
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, mention) in mentions.enumerated() {
            stack.addArrangedSubview(row(mention, query: query, people: people, highlighted: index == 0))
        }
        isHidden = mentions.isEmpty
        guard appearing else { return }
        alpha = 0
        transform = CGAffineTransform(translationX: 0, y: 6).scaledBy(x: 0.97, y: 0.97)
        UIView.animate(springDuration: 0.25, bounce: 0.15) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    func dismiss() {
        mentions = []
        isHidden = true
    }

    private func row(_ mention: GroupPeople.Mention, query: String, people: GroupPeople, highlighted: Bool) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = Self.title(mention.name, query: query)
        if mention.isAgent {
            configuration.subtitle = String(localized: "Assistant")
            configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .preferredFont(forTextStyle: .caption1)
                attributes.foregroundColor = .secondaryLabel
                return attributes
            }
            configuration.image = GroupAgentAvatarView.image(size: Self.avatarSide)
        } else {
            let participant = people.participants[mention.id]
            configuration.image = Self.avatar(AvatarArtwork.image(name: mention.name, avatar: participant?.avatar, side: Self.avatarSide * 3))
        }
        configuration.imagePadding = Spacing.m
        configuration.titlePadding = 1
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Spacing.s, bottom: 0, trailing: Spacing.s)
        configuration.background.cornerRadius = Self.rowHeight / 2
        let button = UIButton(configuration: configuration)
        button.contentHorizontalAlignment = .leading
        button.configurationUpdateHandler = { button in
            let shaded = button.isHighlighted || highlighted
            button.configuration?.background.backgroundColor = shaded ? UIColor.label.withAlphaComponent(0.06) : .clear
        }
        button.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
        button.accessibilityLabel = mention.name
        if mention.isAgent { button.accessibilityIdentifier = "group-mention-agent" }
        button.addAction(UIAction { [weak self] _ in self?.onChoose(mention) }, for: .primaryActionTriggered)
        return button
    }

    private static func title(_ name: String, query: String) -> AttributedString {
        var text = AttributedString(name)
        text.font = .preferredFont(forTextStyle: .body)
        if !query.isEmpty, let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            let body = UIFont.preferredFont(forTextStyle: .body)
            text[range].font = UIFont.systemFont(ofSize: body.pointSize, weight: .semibold)
        }
        return text
    }

    private static func avatar(_ image: UIImage) -> UIImage {
        let bounds = CGRect(x: 0, y: 0, width: avatarSide, height: avatarSide)
        return UIGraphicsImageRenderer(bounds: bounds).image { _ in
            UIBezierPath(ovalIn: bounds).addClip()
            image.draw(in: bounds)
        }
    }
}
