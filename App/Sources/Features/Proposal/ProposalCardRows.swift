import LedgerDomain
import LedgerPersistence
import UIKit

extension ProposalPreview.Line {
    var shortSplit: String {
        if let treat { return treat }
        if exact { return String(localized: "Split by amount") }
        return consumers.count == 1 ? String(localized: "\(consumers[0]) only") : String(localized: "Split evenly by \(consumers.count)")
    }

    var splitLabel: String {
        if let treat { return treat }
        if exact { return consumers.formatted(.list(type: .and)) }
        return consumers.count == 1 ? String(localized: "\(consumers[0]) only") : String(localized: "\(consumers.formatted(.list(type: .and))) (split evenly by \(consumers.count))")
    }
}

final class ProposalDetailsView: UIStackView {
    private enum Field: CaseIterable { case payer, split, listed, note, guests, plan, place }

    private let tile = IconTileView()
    private let merchant = StreamingLabel(.body, weight: .medium)
    // One line: the list measured a wrapped date while the drawn text kept to one line, leaving the second line's height as empty space
    // at the card's bottom, and a draft's wrapped date reflowed when the card was done.
    private let subtitle = StreamingLabel(.footnote, color: .secondaryLabel, lines: 1)
    private let total = StreamingLabel(.title3, weight: .semibold)
    private let settled = UILabel()
    private let grid = UIStackView()
    private let guestsNote = UILabel()
    private let itemsStack = UIStackView()
    private let sharesDivider = ChatCardParts.divider(inset: 0)
    private let sharesHeader = UILabel()
    private let sharesStack = UIStackView()
    private var fields: [Field: GridRowView] = [:]
    private var shownFields: [Field] = []
    private var titleWidths: [NSLayoutConstraint] = []
    private var items: [ItemRowView] = []
    private var shares: [ShareRowView] = []

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.m
        total.font = .amount(.title3, weight: .semibold, rounded: true)
        total.textAlignment = .right
        settled.font = .amount(.caption1)
        settled.adjustsFontForContentSizeCategory = true
        settled.textColor = .secondaryLabel
        let text = UIStackView(arrangedSubviews: [merchant, subtitle])
        text.axis = .vertical
        text.spacing = 2
        let amounts = UIStackView(arrangedSubviews: [total, settled])
        amounts.axis = .vertical
        amounts.alignment = .trailing
        amounts.spacing = 2
        for view in [total, settled, amounts] as [UIView] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let header = UIStackView(arrangedSubviews: [tile, text, amounts])
        header.alignment = .top
        header.spacing = Spacing.m
        header.setCustomSpacing(Spacing.m + Spacing.s + Spacing.m, after: text)
        grid.axis = .vertical
        grid.spacing = Spacing.s
        guestsNote.text = String(localized: "Guests only share the expenses they're selected for and aren't selected by default later.")
        guestsNote.font = .appPreferredFont(forTextStyle: .caption1)
        guestsNote.adjustsFontForContentSizeCategory = true
        guestsNote.textColor = .secondaryLabel
        guestsNote.numberOfLines = 0
        itemsStack.axis = .vertical
        itemsStack.spacing = Spacing.s
        itemsStack.addArrangedSubview(Self.sectionTitle(String(localized: "Items")))
        sharesHeader.text = String(localized: "Each person's share")
        sharesHeader.font = .preferredFont(.subheadline, weight: .semibold)
        sharesStack.axis = .vertical
        sharesStack.spacing = Spacing.m
        for view in [header, ChatCardParts.divider(inset: 0), grid, guestsNote, itemsStack, sharesDivider, sharesHeader, sharesStack] {
            addArrangedSubview(view)
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ preview: ProposalPreview, placeRow: ProposalPlaceRow?, placeTitle: String? = nil, planRow: ProposalPlanRow?, streams: Bool,
              onSelectPlace: @escaping @MainActor (Candidate?) -> Void, onSelectPlan: @escaping @MainActor (Plan?) -> Void) {
        tile.show(symbol: CategoryStyle.symbol(for: preview.category), color: CategoryStyle.color(for: preview.category))
        for label in [merchant, subtitle, total] { label.streams = streams }
        merchant.setText(preview.merchant)
        subtitle.setText([CategoryPresets.displayName(for: preview.category), ExpenseDates.label(preview.occurredAt, preview.endsAt, timeZone: preview.timeZone)].compactMap { $0 }.joined(separator: " · "))
        total.setText(preview.total.formatted)
        settled.text = preview.settled.map { "≈ \($0.formatted)" }
        settled.isHidden = preview.settled == nil

        var visible: [Field] = []
        func text(_ field: Field, _ title: String, _ value: String) {
            visible.append(field)
            row(field, title).showText(value, streams: streams)
        }
        text(.payer, String(localized: "Paid by"), preview.payer)
        if preview.lines.count == 1, let line = preview.lines.first { text(.split, String(localized: "Split"), line.splitLabel) }
        if let original = preview.original { text(.listed, String(localized: "Listed price"), original.formatted) }
        if let note = preview.note, !note.isEmpty { text(.note, String(localized: "Note"), note) }
        if !preview.guests.isEmpty { text(.guests, String(localized: "Guests"), preview.guests.formatted(.list(type: .and))) }
        if let planRow {
            visible.append(.plan)
            row(.plan, String(localized: "Plan")).showPlan(planRow, onSelect: onSelectPlan)
        }
        if let placeRow {
            visible.append(.place)
            row(.place, placeTitle ?? String(localized: "Place")).showPlace(placeRow, onSelect: onSelectPlace)
        }
        arrange(visible)

        guestsNote.isHidden = preview.guests.isEmpty
        let multiple = preview.lines.count > 1
        for view in [itemsStack, sharesDivider, sharesHeader, sharesStack] { view.isHidden = !multiple }
        guard multiple else { return }
        sync(&items, count: preview.lines.count, in: itemsStack, offset: 1, make: ItemRowView.init)
        for (row, line) in zip(items, preview.lines) { row.show(line, streams: streams) }
        sync(&shares, count: preview.shares.count, in: sharesStack, offset: 0, make: ShareRowView.init)
        for (row, share) in zip(shares, preview.shares) { row.show(share, streams: streams) }
    }

    private func row(_ field: Field, _ title: String) -> GridRowView {
        if let row = fields[field] { return row }
        let row = GridRowView(title: title)
        fields[field] = row
        return row
    }

    private func arrange(_ visible: [Field]) {
        guard visible != shownFields else { return }
        shownFields = visible
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        NSLayoutConstraint.deactivate(titleWidths)
        let rows = visible.compactMap { fields[$0] }
        rows.forEach(grid.addArrangedSubview)
        titleWidths = rows.dropFirst().map { $0.title.widthAnchor.constraint(equalTo: rows[0].title.widthAnchor) }
        NSLayoutConstraint.activate(titleWidths)
        grid.isHidden = rows.isEmpty
    }

    private func sync<Row: UIView>(_ rows: inout [Row], count: Int, in stack: UIStackView, offset: Int, make: () -> Row) {
        while rows.count < count { rows.append(make()) }
        let shown = stack.arrangedSubviews.count - offset
        guard shown != count else { return }
        stack.arrangedSubviews.dropFirst(offset).forEach { $0.removeFromSuperview() }
        rows.prefix(count).forEach(stack.addArrangedSubview)
    }

    private static func sectionTitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(.subheadline, weight: .semibold)
        return label
    }
}

final class ProposalAcceptedRowView: UIStackView {
    private let tile = IconTileView()
    private let merchant = UILabel()
    private let detail = UILabel()
    private let plan = UILabel()
    private let total = UILabel()

    init() {
        super.init(frame: .zero)
        alignment = .center
        spacing = Spacing.m
        merchant.font = .preferredFont(.body, weight: .medium)
        merchant.numberOfLines = 0
        let check = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.caption1, weight: .bold))))
        check.tintColor = .matcha
        check.setContentHuggingPriority(.required, for: .horizontal)
        check.setContentCompressionResistancePriority(.required, for: .horizontal)
        for label in [detail, plan] {
            label.font = .appPreferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
        }
        let detailRow = UIStackView(arrangedSubviews: [check, detail])
        detailRow.spacing = Spacing.xs
        detailRow.alignment = .center
        let text = UIStackView(arrangedSubviews: [merchant, detailRow, plan])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = 2
        total.font = .amount(.body, weight: .semibold, rounded: true)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.footnote, weight: .semibold))))
        chevron.tintColor = .tertiaryLabel
        for view in [total, chevron] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        for view in [tile, text, total, chevron] { addArrangedSubview(view) }
        setCustomSpacing(Spacing.m + Spacing.s + Spacing.m, after: text)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ preview: ProposalPreview, planRow: ProposalPlanRow?) {
        tile.show(symbol: CategoryStyle.symbol(for: preview.category), color: CategoryStyle.color(for: preview.category))
        merchant.text = preview.merchant
        let split = preview.lines.count == 1 ? preview.lines.first?.shortSplit : String(localized: "\(preview.lines.count) items")
        detail.text = [String(localized: "Recorded"), preview.payer.isEmpty ? nil : String(localized: "\(preview.payer) paid"), split].compactMap { $0 }.joined(separator: " · ")
        if case .fixed(let value) = planRow {
            plan.text = String(localized: "Plan · \(ProposalPlanRow.label(value))")
            plan.isHidden = false
        } else {
            plan.isHidden = true
        }
        total.text = preview.total.formatted
        accessibilityLabel = [merchant.text, detail.text, plan.isHidden ? nil : plan.text, total.text].compactMap { $0 }.joined(separator: ", ")
    }
}

private final class ItemRowView: UIStackView {
    private let name = StreamingLabel(.body)
    private let quantity = UILabel()
    private let amount = StreamingLabel(.body)
    private let split = StreamingLabel(.caption1, color: .secondaryLabel)

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 2
        quantity.font = .appPreferredFont(forTextStyle: .body)
        quantity.adjustsFontForContentSizeCategory = true
        quantity.textColor = .secondaryLabel
        amount.font = .amount(.body)
        name.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultHigh - 1, for: .horizontal)
        for view in [quantity, amount] {
            view.setContentHuggingPriority(.required, for: .horizontal)
            view.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        let line = UIStackView(arrangedSubviews: [name, quantity, flexibleSpace(), amount])
        line.spacing = Spacing.s
        line.alignment = .center
        addArrangedSubview(line)
        addArrangedSubview(split)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ line: ProposalPreview.Line, streams: Bool) {
        for label in [name, amount, split] { label.streams = streams }
        name.setText(line.name)
        quantity.text = String(localized: "× \(line.quantity)")
        quantity.isHidden = line.quantity <= 1
        amount.setText(line.amount.formatted)
        split.setText(String(localized: "Split: \(line.splitLabel)"))
    }
}

private final class ShareRowView: UIStackView {
    private let name = StreamingLabel(.subheadline)
    private let amount = StreamingLabel(.subheadline)

    init() {
        super.init(frame: .zero)
        spacing = Spacing.s
        alignment = .center
        amount.font = .amount(.subheadline)
        amount.setContentHuggingPriority(.required, for: .horizontal)
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        for view in [name, flexibleSpace(), amount] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(_ share: ProposalPreview.Share, streams: Bool) {
        name.streams = streams
        amount.streams = streams
        name.setText(share.name)
        amount.setText(share.amount.formatted)
    }
}

private final class GridRowView: UIStackView {
    let title = UILabel()
    private let value = StreamingLabel(.subheadline)
    private let menu = MenuValueButton()
    private let searching = UIStackView()

    init(title text: String) {
        super.init(frame: .zero)
        spacing = Spacing.m
        alignment = .center
        title.text = text
        title.font = .appPreferredFont(forTextStyle: .subheadline)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .secondaryLabel
        title.setContentHuggingPriority(.defaultHigh + 1, for: .horizontal)
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        spinner.startAnimating()
        let spinnerBox = UIView()
        spinnerBox.translatesAutoresizingMaskIntoConstraints = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinnerBox.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinnerBox.widthAnchor.constraint(equalToConstant: 12),
            spinnerBox.heightAnchor.constraint(equalToConstant: 12),
            spinner.centerXAnchor.constraint(equalTo: spinnerBox.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: spinnerBox.centerYAnchor),
        ])
        let looking = UILabel()
        looking.text = String(localized: "Looking up…")
        looking.font = .appPreferredFont(forTextStyle: .subheadline)
        looking.adjustsFontForContentSizeCategory = true
        looking.textColor = .secondaryLabel
        for view in [spinnerBox, looking, flexibleSpace()] { searching.addArrangedSubview(view) }
        searching.spacing = 6
        searching.alignment = .center
        let values = UIStackView(arrangedSubviews: [value, menu, searching])
        values.axis = .vertical
        addArrangedSubview(title)
        addArrangedSubview(values)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func showText(_ text: String, color: UIColor = .label, streams: Bool = false) {
        value.streams = streams
        value.textColor = color
        value.setText(text)
        reveal(value)
    }

    func showPlan(_ row: ProposalPlanRow, onSelect: @escaping @MainActor (Plan?) -> Void) {
        switch row {
        case .fixed(let plan):
            showText(ProposalPlanRow.label(plan))
        case .pending(let choices, let selected):
            menu.show(title: ProposalPlanRow.label(selected), count: nil, menu: ProposalMenus.plan(choices, selected: selected, onSelect: onSelect))
            menu.accessibilityIdentifier = "proposal-plan"
            reveal(menu)
        }
    }

    func showPlace(_ row: ProposalPlaceRow, onSelect: @escaping @MainActor (Candidate?) -> Void) {
        func placeMenu(_ candidates: [Candidate], selected: Candidate?, title: String, count: Int?) {
            menu.show(title: title, count: count, menu: ProposalMenus.place(candidates, selected: selected, onSelect: onSelect))
            reveal(menu)
        }
        value.accessibilityIdentifier = "proposal-place"
        menu.accessibilityIdentifier = "proposal-place"
        switch row {
        case .searching: reveal(searching)
        case .fixed(let name, _): showText(name)
        case .unresolved: showText(String(localized: "To be confirmed"), color: .secondaryLabel)
        case .auto(let candidates, let selected):
            placeMenu(candidates, selected: selected, title: selected?.name ?? String(localized: "No place"), count: nil)
        case .multiple(let hintName, let candidates, let selected):
            placeMenu(candidates, selected: selected, title: selected?.name ?? hintName, count: candidates.count)
        }
    }

    private func reveal(_ shown: UIView) {
        for view in [value, menu, searching] as [UIView] { view.isHidden = view !== shown }
    }
}

enum ProposalMenus {
    static func plan(_ choices: [Plan], selected: Plan?, onSelect: @escaping @MainActor (Plan?) -> Void) -> UIMenu {
        let none = UIAction(title: String(localized: "No plan")) { _ in onSelect(nil) }
        none.accessibilityIdentifier = "proposal-plan-none"
        return UIMenu(children: choices.map { plan in
            UIAction(title: ProposalPlanRow.label(plan), image: plan.id == selected?.id ? UIImage(systemName: "checkmark") : nil) { _ in onSelect(plan) }
        } + [none])
    }

    static func place(_ candidates: [Candidate], selected: Candidate?, onSelect: @escaping @MainActor (Candidate?) -> Void) -> UIMenu {
        let none = UIAction(title: String(localized: "No place"), attributes: .destructive) { _ in onSelect(nil) }
        return UIMenu(children: candidates.map { candidate in
            UIAction(title: candidate.address.map { "\(candidate.name) · \($0)" } ?? candidate.name,
                     image: candidate == selected ? UIImage(systemName: "checkmark") : nil) { _ in onSelect(candidate) }
        } + [none])
    }
}

private final class MenuValueButton: UIButton {
    private let content = UIStackView()
    private let titleText = UILabel()
    private let countText = UILabel()

    init() {
        super.init(frame: .zero)
        showsMenuAsPrimaryAction = true
        for label in [titleText, countText] {
            label.font = .appPreferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
        }
        countText.textColor = .secondaryLabel
        countText.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let chevron = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.caption2, weight: .semibold))))
        chevron.tintColor = .secondaryLabel
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [titleText, countText, chevron] { content.addArrangedSubview(view) }
        content.spacing = Spacing.xs
        content.alignment = .center
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { content.alpha = isHighlighted ? 0.5 : 1 }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        content.frame.insetBy(dx: -Spacing.s, dy: -Spacing.s).contains(point)
    }

    func show(title: String, count: Int?, menu: UIMenu) {
        titleText.text = title
        countText.text = count.map { String(localized: "· \($0) options") }
        countText.isHidden = count == nil
        self.menu = menu
        accessibilityLabel = [title, countText.isHidden ? nil : countText.text].compactMap { $0 }.joined(separator: " ")
    }
}

private func flexibleSpace() -> UIView {
    let view = UIView()
    view.setContentHuggingPriority(.init(1), for: .horizontal)
    view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return view
}

private extension UIFont {
    static func amount(_ style: TextStyle, weight: Weight = .regular, rounded: Bool = false) -> UIFont {
        let size = AppTypography.baseFont(style).pointSize
        var font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        if rounded, let descriptor = font.fontDescriptor.withDesign(.rounded) { font = UIFont(descriptor: descriptor, size: size) }
        return UIFontMetrics(forTextStyle: style).appScaledFont(for: font)
    }
}
