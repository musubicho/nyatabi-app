import AgentClient
import UIKit

// A show_card card in the chat, in the proposal-card shell: icon tile, eyebrow and title, the card's tree, its footer.
struct UICardConfiguration: UIContentConfiguration {
    enum Mode: Equatable {
        // Running on this device: controls work.
        case live
        // The model is still writing it: placeholders where data goes, nothing to tap.
        case draft
        // Made on another device: values as text, no buttons.
        case readOnly
        // Submitted, or the chat moved on: what the user changed, and when they submitted.
        case frozen
    }

    var head: UICardPayload.Head
    var symbol: String
    var tree: [CardSession.Node]
    var compact = false
    var mode: Mode
    var changes: [UICardPayload.Change] = []
    var submitted = false
    var submittedAt: Date?
    var settings: [String: String] = [:]
    // A render or an event failed after the card was sent: it keeps its last good frame and says so.
    var failed = false
    // Why a read-only card cannot be used here.
    var readOnlyNote = String(localized: "Use this card on the device that made it.")
    var actions = UICardActions()

    init(payload: UICardPayload, mode: Mode) {
        head = payload.head
        symbol = payload.symbol
        tree = payload.tree
        compact = payload.compact == true
        self.mode = mode
        changes = payload.changes ?? []
        submitted = payload.submitted != nil
        submittedAt = payload.submittedAt
    }

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { UICardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> UICardConfiguration { self }
}

final class UICardContentView: ChatCardContentView<UICardConfiguration> {
    private let header = UICardHeaderView()
    private let body = UIStackView()
    private let trailer = UIStackView()
    private let renderer = UICardRenderer()

    override init(configuration: UICardConfiguration) {
        super.init(configuration: configuration)
        body.axis = .vertical
        body.spacing = Spacing.m
        trailer.axis = .vertical
        trailer.spacing = Spacing.s
        for view in [header, body, trailer] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        let mode = current.mode
        setDrafting(mode == .draft)
        card.isUserInteractionEnabled = mode != .draft
        header.show(current.head, symbol: current.symbol)
        trailer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        renderer.context = UICardRenderer.Context(
            interactive: mode == .live, drafting: mode == .draft, hidesFooter: mode == .readOnly || mode == .frozen,
            settings: current.settings, changes: Dictionary(current.changes.map { ($0.id, $0) }, uniquingKeysWith: { $1 }), actions: current.actions)
        if current.compact, mode != .draft {
            // Only screens to open: they stay at the header's trailing edge, on every device and after the card settles.
            body.isHidden = true
            renderer.context.hidesFooter = false
            renderer.inFooter { header.setTrailing(renderer.views(for: UICardRenderer.find("OpenScreen", in: current.tree))) }
        } else if mode == .frozen, !current.changes.isEmpty {
            header.setTrailing([])
            body.isHidden = false
            body.setArranged([UICardChangesView(UICardSummary.lines(current.changes))])
        } else {
            header.setTrailing([])
            body.isHidden = false
            renderer.render(current.tree, into: body)
        }
        if mode == .frozen, current.submitted { trailer.addArrangedSubview(UICardStatusView(UICardSummary.status(current.submittedAt))) }
        if mode == .readOnly, !current.compact { trailer.addArrangedSubview(ChatCardParts.note(current.readOnlyNote)) }
        if current.failed { trailer.addArrangedSubview(ChatCardParts.warning(String(localized: "This card ran into a problem."))) }
        trailer.isHidden = trailer.arrangedSubviews.isEmpty
        resizeCell()
    }
}

final class UICardHeaderView: UIStackView {
    private let tile = IconTileView()
    private let eyebrow = UILabel()
    private let title = UILabel()
    private let trailing = UIStackView()

    init() {
        super.init(frame: .zero)
        alignment = .center
        spacing = Spacing.m
        eyebrow.font = .appPreferredFont(forTextStyle: .caption1)
        eyebrow.textColor = .secondaryLabel
        eyebrow.numberOfLines = 0
        title.font = .preferredFont(.body, weight: .semibold)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [eyebrow, title])
        labels.axis = .vertical
        labels.spacing = 1
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        trailing.spacing = Spacing.s
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        for view in [tile, labels, trailing] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ head: UICardPayload.Head, symbol: String) {
        tile.show(symbol: symbol)
        eyebrow.attributedText = UICardText.content(head.eyebrow.map(AgentValue.string), font: eyebrow.font, color: .secondaryLabel)
        eyebrow.isHidden = head.eyebrow == nil
        title.attributedText = UICardText.content(head.title.map(AgentValue.string), font: title.font, color: .label)
        title.isHidden = head.title == nil
    }

    func setTrailing(_ views: [UIView]) {
        trailing.setArranged(views)
        trailing.isHidden = views.isEmpty
    }
}

// A settled card's record: how many settings it changed, each from its old value (struck through) to the new one.
final class UICardChangesView: UIStackView {
    init(_ lines: [UICardSummary.Line]) {
        super.init(frame: .zero)
        axis = .vertical
        let heading = UILabel()
        heading.text = UICardSummary.heading(lines.count)
        heading.font = .appPreferredFont(forTextStyle: .footnote)
        heading.textColor = .secondaryLabel
        addArrangedSubview(heading)
        setCustomSpacing(Spacing.xs, after: heading)
        for (index, line) in lines.enumerated() {
            if index > 0 { addArrangedSubview(ChatCardParts.divider(inset: 0)) }
            addArrangedSubview(Self.row(line))
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    private static func row(_ line: UICardSummary.Line) -> UIView {
        let font = UIFont.appPreferredFont(forTextStyle: .subheadline)
        let title = UILabel()
        title.text = line.title
        title.font = font
        title.numberOfLines = 0
        let change = UILabel()
        let text = NSMutableAttributedString(string: line.from, attributes: [.font: font, .foregroundColor: UIColor.tertiaryLabel,
                                                                             .strikethroughStyle: NSUnderlineStyle.single.rawValue])
        text.append(NSAttributedString(string: " → ", attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]))
        text.append(NSAttributedString(string: line.to, attributes: [.font: UIFont.preferredFont(.subheadline, weight: .medium), .foregroundColor: UIColor.label]))
        change.attributedText = text
        change.textAlignment = .right
        change.numberOfLines = 0
        change.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [title, change])
        row.spacing = Spacing.s
        row.alignment = .firstBaseline
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.s, leading: 0, bottom: Spacing.s, trailing: 0)
        row.isAccessibilityElement = true
        row.accessibilityLabel = String(localized: "\(line.title), \(line.from) to \(line.to)")
        return row
    }
}

// "Submitted · 21:15" under a hairline.
final class UICardStatusView: UIStackView {
    init(_ text: String) {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.s
        let check = UIImageView(image: UIImage(systemName: "checkmark"))
        check.tintColor = .matcha
        check.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small)
        let label = UILabel()
        label.text = text
        label.font = .appPreferredFont(forTextStyle: .footnote)
        label.textColor = .matcha
        check.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [check, label, spacer])
        row.spacing = Spacing.xs + 2
        row.alignment = .center
        for view in [ChatCardParts.divider(inset: 0), row] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}
