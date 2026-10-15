import LedgerPersistence
import UIKit

struct MemoryNotice: Decodable, Hashable, Identifiable {
    var id: String
    var op: String?
    var text: String
    var feature: String
    var dimension: String
    var lifetime: String?
    var source: String?
    var observations: Int?
    var subject: String?
    var resident: Bool?

    var label: String {
        guard let subject, !text.hasPrefix(subject) else { return text }
        return "\(subject) \(text)"
    }

    var isGuess: Bool { op == "add" && source == "inferred" && (observations ?? 1) < 2 }
    var isForget: Bool { op == "delete" }

    static func decode(_ payload: String?) -> [MemoryNotice] {
        struct Body: Decodable { var items: [MemoryNotice] }
        return (try? JSONDecoder().decode(Body.self, from: Data((payload ?? "").utf8)).items) ?? []
    }
}

struct MemoryCardState {
    var expanded = false
    var flipped: Set<String> = []
    var error: String?
}

struct MemoryCardConfiguration: UIContentConfiguration {
    var used: Bool
    var items: [MemoryNotice]
    var state: MemoryCardState
    var onToggle: @MainActor (Bool) -> Void
    var onFlip: @MainActor (MemoryNotice) -> Void
    var onManage: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { MemoryCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> MemoryCardConfiguration { self }

    private var saved: [MemoryNotice] { items.filter { !$0.isForget && !$0.isGuess } }

    var rows: [MemoryNotice] { used ? items : saved + items.filter(\.isForget) + items.filter(\.isGuess) }

    var title: String {
        if used { return String(localized: "Used \(items.count) memories") }
        let forgot = items.filter(\.isForget).count
        let guessed = items.filter(\.isGuess).count
        return [
            saved.isEmpty ? nil : String(localized: "Saved \(saved.count) memories"),
            forgot == 0 ? nil : String(localized: "Forgot \(forgot)"),
            guessed == 0 ? nil : String(localized: "Guessed \(guessed)"),
        ].compactMap { $0 }.joined(separator: " · ")
    }

    func struck(_ item: MemoryNotice) -> Bool {
        state.flipped.contains(item.id) != item.isForget
    }

    func action(_ item: MemoryNotice) -> String? {
        let flipped = state.flipped.contains(item.id)
        if used { return flipped ? String(localized: "Undo") : String(localized: "Not Right") }
        return item.isForget && !flipped ? String(localized: "Undo") : nil
    }

    func detail(_ item: MemoryNotice) -> String {
        let flipped = state.flipped.contains(item.id)
        if used {
            if flipped { return String(localized: "Forgotten") }
            return item.resident == true ? String(localized: "Always used") : String(localized: "Used for this question")
        }
        if item.isForget { return flipped ? String(localized: "Restored") : String(localized: "Forgotten") }
        if item.isGuess { return String(localized: "Inferred · used once you mention it again") }
        switch item.op ?? "" {
        case "update": return String(localized: "Updated")
        case "reinforce": return String(localized: "Mentioned again")
        default: break
        }
        if item.subject != nil { return String(localized: "Visible to ledger members") }
        return switch item.lifetime {
        case "trip": String(localized: "This trip")
        case "recent": String(localized: "Recent")
        default: String(localized: "Long-term")
        }
    }
}

final class MemoryCardContentView: ChatCardContentView<MemoryCardConfiguration> {
    private let header = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let chevron = UIImageView()
    private let body = UIStackView()
    private var expanded = false
    private var rowTop: NSLayoutConstraint!
    private var rowBottom: NSLayoutConstraint!
    private var headerMinHeight: NSLayoutConstraint!

    override init(configuration: MemoryCardConfiguration) {
        super.init(configuration: configuration)
        card.inset = 0
        card.stack.spacing = 0
        card.stack.isLayoutMarginsRelativeArrangement = true
        card.stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l)

        let icon = UIImageView(image: MusubiIcon.uiImage(for: "bookmark"))
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .preferredFont(.footnote, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .secondaryLabel
        titleLabel.numberOfLines = 0
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        chevron.tintColor = .secondaryLabel
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small).applying(UIImage.SymbolConfiguration(weight: .bold))
        let iconColumn = UIView()
        iconColumn.addSubview(icon)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [iconColumn, titleLabel, chevron, spacer])
        row.spacing = Spacing.s
        row.setCustomSpacing(Spacing.m, after: iconColumn)
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(row)
        rowTop = row.topAnchor.constraint(equalTo: header.topAnchor)
        rowBottom = row.bottomAnchor.constraint(equalTo: header.bottomAnchor)
        headerMinHeight = header.heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        NSLayoutConstraint.activate([
            iconColumn.widthAnchor.constraint(equalToConstant: 32),
            iconColumn.heightAnchor.constraint(equalToConstant: 20),
            icon.centerXAnchor.constraint(equalTo: iconColumn.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconColumn.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            rowTop,
            rowBottom,
            row.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: header.trailingAnchor),
        ])
        header.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .primaryActionTriggered)

        body.axis = .vertical
        body.isLayoutMarginsRelativeArrangement = true
        body.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Spacing.m, trailing: 0)
        card.stack.addArrangedSubview(header)
        card.stack.addArrangedSubview(body)
        apply()
    }

    override func apply() {
        titleLabel.text = current.title
        header.accessibilityIdentifier = "memory-card-toggle"
        header.accessibilityLabel = current.title
        body.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, item) in current.rows.enumerated() {
            if index > 0 { body.addArrangedSubview(ChatCardParts.divider(inset: 44)) }
            let row = MemoryRowView()
            row.show(item, detail: current.detail(item), struck: current.struck(item), action: current.action(item), prominent: item.isForget)
            row.onAction = { [weak self] in self?.current.onFlip(item) }
            body.addArrangedSubview(row)
        }
        if let error = current.state.error {
            let label = UILabel()
            label.text = error
            label.font = .appPreferredFont(forTextStyle: .footnote)
            label.textColor = .systemRed
            label.numberOfLines = 0
            body.addArrangedSubview(label)
        }
        if !current.used {
            let manage = ChatCardParts.trailing([ChatCardParts.button(String(localized: "Manage")) { [weak self] in self?.current.onManage() }])
            body.addArrangedSubview(manage)
            body.arrangedSubviews.dropLast().last.map { body.setCustomSpacing(Spacing.s, after: $0) }
        }
        setExpanded(current.state.expanded, animated: false)
    }

    private func toggle() {
        current.onToggle(!expanded)
        setExpanded(!expanded, animated: true)
    }

    private func setExpanded(_ value: Bool, animated: Bool) {
        expanded = value
        chevron.image = UIImage(systemName: value ? "chevron.up" : "chevron.right")
        header.accessibilityValue = value ? String(localized: "Expanded") : String(localized: "Collapsed")
        card.layer.borderWidth = value ? 1 : 0
        let change = {
            self.rowTop.constant = value ? Spacing.s : Spacing.s + 2
            self.rowBottom.constant = value ? -Spacing.s : 0
            self.headerMinHeight.isActive = value
            self.body.isHidden = !value
            self.body.alpha = value ? 1 : 0
            self.card.backgroundColor = value ? .cardBackground : .clear
        }
        guard animated else { return change() }
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else {
            change()
            return resizeCell()
        }
        layoutIfNeeded()
        UIView.animate(springDuration: 0.4, bounce: 0, options: [.allowUserInteraction]) {
            change()
            self.resizeCell()
            self.layoutIfNeeded()
        }
    }
}

private final class MemoryRowView: UIView {
    var onAction: (() -> Void)?
    private let tile = IconTileView()
    private let title = UILabel()
    private let detail = UILabel()
    private let row = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .appPreferredFont(forTextStyle: .body)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        detail.font = .appPreferredFont(forTextStyle: .footnote)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        row.addArrangedSubview(tile)
        row.addArrangedSubview(text)
        row.alignment = .center
        row.spacing = Spacing.m
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ item: MemoryNotice, detail text: String, struck: Bool, action: String?, prominent: Bool) {
        tile.show(symbol: MemoryLabels.symbol(item.dimension))
        title.attributedText = NSAttributedString(string: item.label, attributes: struck
            ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: UIColor.secondaryLabel]
            : [.foregroundColor: UIColor.label])
        detail.text = text
        guard let action else { return }
        let button = UIButton.capsule(prominent || struck ? .tint : .neutral)
        button.configuration?.title = action
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)
        row.addArrangedSubview(button)
    }
}
