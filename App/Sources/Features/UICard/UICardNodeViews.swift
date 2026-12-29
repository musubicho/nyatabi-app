import AgentClient
import UIKit

final class UICardSectionView: UIStackView, UICardNodeView {
    private let title = UILabel()
    private let rows = UIStackView()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.xs
        title.font = .appPreferredFont(forTextStyle: .footnote)
        title.textColor = .secondaryLabel
        title.numberOfLines = 0
        rows.axis = .vertical
        for view in [title, rows] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        let text = UICardText.content(node.props["title"], font: title.font, color: .secondaryLabel)
        title.attributedText = text
        title.isHidden = text == nil
        rows.setArranged(renderer.views(for: node.children, separated: true))
    }
}

// A read-only line: an optional icon tile, the label with its detail under it, and a value at the trailing edge.
final class UICardRowView: UIStackView, UICardNodeView {
    private let tile = IconTileView()
    private let label = UILabel()
    private let detail = UILabel()
    private let value = UILabel()

    init() {
        super.init(frame: .zero)
        alignment = .center
        spacing = Spacing.m
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
        label.font = .appPreferredFont(forTextStyle: .body)
        label.numberOfLines = 0
        detail.font = .appPreferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        value.setContentCompressionResistancePriority(.required, for: .horizontal)
        value.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [label, detail])
        labels.axis = .vertical
        labels.spacing = 2
        for view in [tile, labels, value] { addArrangedSubview(view) }
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        let icon = node.props["icon"]?.string.flatMap { UICardPayload.symbols[$0] }
        tile.isHidden = icon == nil
        if let icon { tile.show(symbol: icon) }
        label.attributedText = UICardText.content(node.props["label"], font: label.font, color: .label)
        let detailText = UICardText.content(node.props["detail"], font: detail.font, color: .secondaryLabel)
        detail.attributedText = detailText
        detail.isHidden = detailText == nil
        let valueText = UICardText.content(node.props["value"], font: UICardText.number(.body, weight: .regular, rounded: false), color: .label)
        value.attributedText = valueText
        value.isHidden = valueText == nil
    }
}

// Text, a bare text node, or an amount on its own line.
final class UICardTextView: UILabel, UICardNodeView {
    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        numberOfLines = 0
        switch node.type {
        case "Money":
            attributedText = NSAttributedString(string: UICardText.money(node), attributes: [.font: UICardText.number(.title3), .foregroundColor: UIColor.label])
        case "#text":
            attributedText = UICardText.attributed([node], font: .appPreferredFont(forTextStyle: .body), color: .label)
        default:
            let color: UIColor = switch node.props["tone"]?.string {
            case "secondary": .secondaryLabel
            case "warning": .systemOrange
            default: .label
            }
            attributedText = UICardText.attributed(node.children, font: .appPreferredFont(forTextStyle: .body), color: color)
        }
    }
}

// A hint on a soft fill, led by a lightbulb (a warning by the triangle).
final class UICardNoteView: UIView, UICardNodeView {
    private let glyph = UIImageView()
    private let label = UILabel()

    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor.iconInk.withAlphaComponent(0.06)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        label.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [glyph, label])
        row.spacing = Spacing.s
        row.alignment = .firstBaseline
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        let warning = node.props["tone"]?.string == "warning"
        // The warning triangle is a status glyph; an ordinary hint leads with the Musubi info icon.
        let side = UIFont.appPreferredFont(forTextStyle: .footnote).pointSize
        glyph.image = warning ? UIImage(systemName: "exclamationmark.triangle") : MusubiIcon.uiImage(for: "info.circle", side: side)
        glyph.tintColor = warning ? .systemOrange : .secondaryLabel
        label.attributedText = UICardText.attributed(node.children, font: .appPreferredFont(forTextStyle: .footnote), color: .secondaryLabel)
    }
}

// A button that changes the card's own state: a small capsule in the body, glass in the footer.
final class UICardButtonView: UIView, UICardNodeView {
    private var button: UIButton?
    private var node = ""
    private var actions = UICardActions()

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        self.node = node.id
        actions = renderer.context.actions
        let title = node.props["label"]?.string ?? ""
        if button == nil {
            let made: UIButton = if renderer.placement == .footer {
                ChatCardParts.button(title) { [weak self] in self?.press() }
            } else {
                UIButton.capsule(node.props["role"]?.string == "tint" ? .tint : .neutral)
            }
            if renderer.placement == .body { made.addAction(UIAction { [weak self] _ in self?.press() }, for: .primaryActionTriggered) }
            made.translatesAutoresizingMaskIntoConstraints = false
            addSubview(made)
            NSLayoutConstraint.activate([
                made.topAnchor.constraint(equalTo: topAnchor), made.bottomAnchor.constraint(equalTo: bottomAnchor),
                made.leadingAnchor.constraint(equalTo: leadingAnchor), made.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            ])
            button = made
        }
        button?.configuration?.title = title
        button?.isEnabled = renderer.context.interactive
    }

    private func press() { actions.event(node, .press, nil) }
}

// Opens an app screen; it only navigates, so it works on any device and after the card has settled.
final class UICardOpenScreenView: UIView, UICardNodeView {
    private let button = UIButton.capsule(.tint)
    private var screen = ""
    private var actions = UICardActions()

    init() {
        super.init(frame: .zero)
        button.configuration?.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        button.configuration?.imagePlacement = .trailing
        button.configuration?.imagePadding = Spacing.xs
        button.addAction(UIAction { [weak self] _ in self.map { $0.actions.openScreen($0.screen) } }, for: .primaryActionTriggered)
        button.accessibilityIdentifier = "ui-card-open-screen"
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // As wide as its button, so a row it sits in gives the spare width to the words beside it.
    override var intrinsicContentSize: CGSize { button.intrinsicContentSize }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        screen = node.props["screen"]?.string ?? ""
        actions = renderer.context.actions
        button.configuration?.title = node.props["label"]?.string ?? actions.screenTitle(screen) ?? String(localized: "Open")
        button.isEnabled = !renderer.context.drafting
        invalidateIntrinsicContentSize()
    }
}

final class UICardSubmitView: UIView, UICardNodeView {
    private lazy var button = ChatCardParts.button("", prominent: true, identifier: "ui-card-submit") { [weak self] in
        self.map { $0.actions.submit($0.node) }
    }
    private var node = ""
    private var actions = UICardActions()

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        self.node = node.id
        actions = renderer.context.actions
        if button.superview == nil {
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
            NSLayoutConstraint.activate([
                button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor),
                button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
        button.configuration?.title = node.props["label"]?.string ?? String(localized: "Done")
        button.isEnabled = renderer.context.interactive
    }
}

// The bottom bar: screens to open on the left, the card's own buttons and Submit on the right.
final class UICardFooterView: UIStackView, UICardNodeView {
    private let leading = UIStackView()
    private let trailing = UIStackView()

    init() {
        super.init(frame: .zero)
        alignment = .center
        spacing = Spacing.s
        leading.spacing = Spacing.s
        trailing.spacing = Spacing.s
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for view in [leading, spacer, trailing] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        let items = UICardRenderer.flatten(node.children)
        renderer.inFooter {
            leading.setArranged(renderer.views(for: items.filter { $0.type == "OpenScreen" }))
            trailing.setArranged(renderer.views(for: items.filter { $0.type != "OpenScreen" }))
        }
    }
}

// What a draft could not read yet: a grey bar where the block will be.
final class UICardSkeletonView: UIView, UICardNodeView {
    init() {
        super.init(frame: .zero)
        let bar = UIView()
        bar.backgroundColor = .tertiarySystemFill
        bar.layer.cornerRadius = 4
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.xs), bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xs),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor), bar.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.6),
            bar.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {}
}
