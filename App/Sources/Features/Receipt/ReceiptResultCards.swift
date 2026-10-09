import LedgerDomain
import LedgerPersistence
import UIKit

class ReceiptCardView: UIView {
    let stack = UIStackView()

    init(spacing: CGFloat = Spacing.l) {
        super.init(frame: .zero)
        backgroundColor = .cardBackground
        layer.cornerRadius = Spacing.radius
        layer.cornerCurve = .continuous
        stack.axis = .vertical
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.l),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Spacing.l),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Spacing.l),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.l),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

final class ReceiptThumbnailButton: UIButton {
    private let picture = UIImageView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.layer.cornerRadius = 6
        picture.layer.cornerCurve = .continuous
        picture.layer.borderWidth = 0.5
        picture.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
        for view in [picture] {
            view.isUserInteractionEnabled = false
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.1
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 52),
            heightAnchor.constraint(equalToConstant: 65),
            picture.topAnchor.constraint(equalTo: topAnchor),
            picture.bottomAnchor.constraint(equalTo: bottomAnchor),
            picture.leadingAnchor.constraint(equalTo: leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        accessibilityLabel = String(localized: "Zoom In")
        accessibilityIdentifier = "receipt-zoom"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.6 : 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 6).cgPath
    }

    func show(_ image: UIImage) {
        picture.image = image
    }
}

final class ReceiptSkeletonView: ReceiptCardView {
    private let label = UILabel()

    init() {
        super.init()
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        spinner.startAnimating()
        label.text = String(localized: "Reading…")
        label.font = .preferredFont(.footnote, weight: .semibold)
        label.textColor = .secondaryLabel
        let status = UIStackView(arrangedSubviews: [spinner, label])
        status.spacing = Spacing.xs
        let lines = UIStackView(arrangedSubviews: [Self.bar(150, 14), Self.bar(96, 10)])
        lines.axis = .vertical
        lines.alignment = .leading
        lines.spacing = 6
        let header = UIStackView(arrangedSubviews: [Self.bar(32, 32, radius: Spacing.s), lines])
        header.spacing = Spacing.m
        header.alignment = .center
        let rows = UIStackView(arrangedSubviews: [Self.row(52, 72), Self.row(40, 88)])
        rows.axis = .vertical
        rows.spacing = 10
        for view in [status, header, Self.bar(168, 30), rows] { stack.addArrangedSubview(view) }
        stack.alignment = .leading
        rows.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        isAccessibilityElement = true
        accessibilityLabel = label.text
        accessibilityIdentifier = "receipt-skeleton"
    }

    func show(reconnecting: Bool) {
        label.text = reconnecting ? String(localized: "Can't reach the server. Retrying…") : String(localized: "Reading…")
        accessibilityLabel = label.text
    }

    private static func bar(_ width: CGFloat, _ height: CGFloat, radius: CGFloat? = nil) -> UIView {
        let bar = UIView()
        bar.backgroundColor = UIColor.label.withAlphaComponent(0.07)
        bar.layer.cornerRadius = radius ?? height / 2.4
        bar.layer.cornerCurve = .continuous
        bar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([bar.widthAnchor.constraint(equalToConstant: width), bar.heightAnchor.constraint(equalToConstant: height)])
        return bar
    }

    private static func row(_ title: CGFloat, _ value: CGFloat) -> UIView {
        UIStackView(arrangedSubviews: [bar(title, 12), receiptSpacer(), bar(value, 12)])
    }
}

final class ReceiptExpenseCardView: ReceiptCardView {
    let thumbnail = ReceiptThumbnailButton()
    private let handled = receiptHandledLabel()
    private let tile = IconTileView()
    private let merchant = UILabel()
    private let subtitle = UILabel()
    private let amount = UILabel()
    private let settled = UILabel()
    private let payer = ReceiptFieldRow(String(localized: "Paid by"))
    private let split = ReceiptFieldRow(String(localized: "Split"))
    private let plan = ReceiptFieldRow(String(localized: "Plan"))
    private let place = ReceiptFieldRow(String(localized: "Place"))
    private let itemsDivider = ChatCardParts.divider(inset: 0)
    private let items = UIStackView()
    private let fix = ReceiptFixRow()
    private var onZoom: () -> Void = {}

    init() {
        super.init()
        merchant.font = .preferredFont(.body, weight: .medium)
        merchant.numberOfLines = 2
        merchant.accessibilityIdentifier = "receipt-merchant"
        subtitle.font = .preferredFont(forTextStyle: .footnote)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 2
        let text = UIStackView(arrangedSubviews: [merchant, subtitle])
        text.axis = .vertical
        text.spacing = 2
        let header = UIStackView(arrangedSubviews: [tile, text, thumbnail])
        header.alignment = .top
        header.spacing = Spacing.m
        thumbnail.addAction(UIAction { [weak self] _ in self?.onZoom() }, for: .primaryActionTriggered)
        amount.font = Self.rounded(.largeTitle, weight: .semibold)
        amount.adjustsFontSizeToFitWidth = true
        amount.accessibilityIdentifier = "receipt-amount"
        settled.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        settled.textColor = .secondaryLabel
        let amounts = UIStackView(arrangedSubviews: [amount, settled])
        amounts.axis = .vertical
        amounts.spacing = 2
        payer.value.accessibilityIdentifier = "receipt-payer"
        split.value.accessibilityIdentifier = "receipt-split"
        let fields = UIStackView(arrangedSubviews: [payer, split, plan, place])
        fields.axis = .vertical
        fields.spacing = 10
        items.axis = .vertical
        items.spacing = Spacing.xs
        for view in [handled, header, amounts, fields, itemsDivider, items, fix] { stack.addArrangedSubview(view) }
        stack.setCustomSpacing(Spacing.m, after: handled)
        stack.setCustomSpacing(Spacing.m, after: header)
    }

    func show(_ preview: ProposalPreview, handled label: String? = nil, planRow: ProposalPlanRow?, placeRow: ProposalPlaceRow?, image: UIImage?,
              onSelectPlan: @escaping @MainActor (Plan?) -> Void, onSelectPlace: @escaping @MainActor (Candidate?) -> Void,
              onZoom: @escaping () -> Void, onEdit: (() -> Void)?, onRevise: (() -> Void)?) {
        handled.isHidden = label == nil
        (handled.arrangedSubviews[1] as? UILabel)?.text = label
        tile.show(symbol: CategoryStyle.symbol(for: preview.category, merchant: preview.merchant), color: CategoryStyle.color(for: preview.category))
        merchant.text = preview.merchant
        subtitle.text = [ExpenseDates.label(preview.occurredAt, preview.endsAt), CategoryPresets.displayName(for: preview.category)].compactMap { $0 }.joined(separator: " · ")
        thumbnail.isHidden = image == nil
        if let image { thumbnail.show(image) }
        self.onZoom = onZoom
        amount.text = preview.total.formatted
        settled.text = preview.settled.map { "≈ \($0.formatted)" }
        settled.isHidden = preview.settled == nil
        payer.showText(preview.payer)
        split.showText(Self.split(preview))
        plan.isHidden = planRow == nil
        if let planRow { plan.showPlan(planRow, onSelect: onSelectPlan) }
        place.isHidden = placeRow == nil
        if let placeRow { place.showPlace(placeRow, onSelect: onSelectPlace) }
        let multiple = preview.lines.count > 1
        itemsDivider.isHidden = !multiple
        items.isHidden = !multiple
        items.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if multiple {
            for line in preview.lines {
                items.addArrangedSubview(Self.item(line.quantity > 1 ? "\(line.name) × \(line.quantity)" : line.name, line.amount.plainText))
            }
        }
        fix.show(onEdit: onEdit, onRevise: onRevise)
    }

    private static func split(_ preview: ProposalPreview) -> String {
        let lines = preview.lines
        guard let first = lines.first else { return "" }
        let uniform = Set(lines.map(\.consumers)).count == 1 && Set(lines.map(\.treat)).count == 1 && !lines.contains { $0.exact }
        return lines.count == 1 || uniform ? first.shortSplit : String(localized: "\(lines.count) items")
    }

    private static func item(_ name: String, _ value: String) -> UIView {
        let title = UILabel()
        title.text = name
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.textColor = .secondaryLabel
        title.numberOfLines = 2
        let amount = UILabel()
        amount.text = value
        amount.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
        amount.textColor = .secondaryLabel
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [title, receiptSpacer(), amount])
        row.spacing = Spacing.s
        row.alignment = .firstBaseline
        return row
    }

    static func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: style).pointSize
        var font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        if let descriptor = font.fontDescriptor.withDesign(.rounded) { font = UIFont(descriptor: descriptor, size: size) }
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }
}

final class ReceiptBookingCardView: ReceiptCardView {
    private let plan = BookingPlanRowView()
    private let paymentDivider = ChatCardParts.divider(inset: 0)
    private let paymentTitle = receiptSectionTitle(String(localized: "Expense"))
    private let payment = BookingPaymentRowView()
    private let paymentError = UILabel()
    private let fix = ReceiptFixRow()

    init() {
        super.init(spacing: Spacing.s)
        paymentError.font = .preferredFont(forTextStyle: .subheadline)
        paymentError.textColor = .systemOrange
        paymentError.numberOfLines = 0
        for view in [receiptSectionTitle(String(localized: "Plan")), plan, paymentDivider, paymentTitle, payment, paymentError, fix] {
            stack.addArrangedSubview(view)
        }
        stack.setCustomSpacing(Spacing.m, after: paymentError)
        stack.setCustomSpacing(Spacing.m, after: payment)
    }

    func show(_ proposal: BookingProposal, payment result: Result<ProposalPreview, Error>?, myName: String?, onRevise: (() -> Void)?) {
        plan.show(kind: proposal.booking.kind, title: BookingCardConfiguration.title(proposal), detail: BookingCardConfiguration.detail(proposal.booking))
        for view in [paymentDivider, paymentTitle] { view.isHidden = result == nil }
        payment.isHidden = true
        paymentError.isHidden = true
        switch result {
        case .success(let preview):
            payment.isHidden = false
            payment.show(preview, kind: proposal.booking.kind, myName: myName)
        case .failure(let error):
            paymentError.isHidden = false
            let text = NSMutableAttributedString(attachment: NSTextAttachment(image: UIImage(systemName: "exclamationmark.triangle")?
                .withTintColor(.systemOrange, renderingMode: .alwaysOriginal) ?? UIImage()))
            text.append(NSAttributedString(string: " " + NetworkFailure.message(error)))
            paymentError.attributedText = text
        case nil:
            break
        }
        fix.show(onEdit: nil, onRevise: onRevise)
    }
}

final class ReceiptPlanCardView: ReceiptCardView {
    private let plan = BookingPlanRowView()

    init() {
        super.init(spacing: Spacing.s)
        let handled = receiptHandledLabel()
        (handled.arrangedSubviews[1] as? UILabel)?.text = String(localized: "Plan updated")
        stack.addArrangedSubview(handled)
        stack.addArrangedSubview(plan)
    }

    func show(_ value: Plan) {
        plan.show(kind: value.kind, title: value.title, detail: BookingCardConfiguration.detail(PlanDraftInput(
            kind: value.kind, title: value.title, startDate: value.startDate, startTime: value.startTime, endDate: value.endDate,
            endTime: value.endTime, confirmation: value.confirmation)))
    }
}

final class ReceiptNoticeCardView: ReceiptCardView {
    struct Action {
        var title: String
        var id: String
        var run: () -> Void
        init(_ title: String, _ id: String, _ run: @escaping () -> Void) {
            self.title = title
            self.id = id
            self.run = run
        }
    }

    private let title = UILabel()
    private let detail = UILabel()
    private let secondary = ReceiptNoticeCardView.button(.glass())
    private let primary = ReceiptNoticeCardView.button(.prominentGlass())
    private let buttons = UIStackView()
    private var actions: (secondary: Action?, primary: Action?)

    init() {
        super.init(spacing: Spacing.s)
        title.font = ReceiptExpenseCardView.rounded(.headline, weight: .bold)
        title.textAlignment = .center
        title.numberOfLines = 0
        title.accessibilityIdentifier = "receipt-notice"
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.textColor = .secondaryLabel
        detail.textAlignment = .center
        detail.numberOfLines = 4
        secondary.configuration?.baseForegroundColor = .label
        secondary.addAction(UIAction { [weak self] _ in self?.actions.secondary?.run() }, for: .primaryActionTriggered)
        primary.addAction(UIAction { [weak self] _ in self?.actions.primary?.run() }, for: .primaryActionTriggered)
        buttons.addArrangedSubview(secondary)
        buttons.addArrangedSubview(primary)
        buttons.spacing = Spacing.s
        let row = UIStackView(arrangedSubviews: [receiptSpacer(), buttons, receiptSpacer()])
        row.distribution = .equalCentering
        for view in [title, detail, row] { stack.addArrangedSubview(view) }
        stack.setCustomSpacing(Spacing.m, after: detail)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard detail.preferredMaxLayoutWidth != stack.bounds.width else { return }
        title.preferredMaxLayoutWidth = stack.bounds.width
        detail.preferredMaxLayoutWidth = stack.bounds.width
        super.layoutSubviews()
    }

    func show(title text: String, detail note: String? = nil, secondary second: Action? = nil, primary first: Action? = nil) {
        title.text = text
        detail.text = note
        detail.isHidden = note?.isEmpty ?? true
        actions = (second, first)
        for (button, action) in [(secondary, second), (primary, first)] {
            button.isHidden = action == nil
            button.configuration?.title = action?.title
            button.accessibilityIdentifier = action?.id
        }
        buttons.superview?.isHidden = second == nil && first == nil
        stack.setCustomSpacing(Spacing.m, after: detail.isHidden ? title : detail)
    }

    private static func button(_ base: UIButton.Configuration) -> UIButton {
        var configuration = base
        configuration.cornerStyle = .capsule
        return UIButton(configuration: configuration)
    }
}

final class ReceiptFieldRow: UIStackView {
    let value = UILabel()
    private let title = UILabel()
    private let menu = UIButton(configuration: .plain())
    private let searching = UIStackView()

    init(_ text: String) {
        super.init(frame: .zero)
        spacing = Spacing.m
        alignment = .center
        title.text = text
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.textColor = .secondaryLabel
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.setContentHuggingPriority(.required, for: .horizontal)
        value.font = .preferredFont(forTextStyle: .subheadline)
        value.textAlignment = .right
        menu.showsMenuAsPrimaryAction = true
        menu.configuration?.contentInsets = .zero
        menu.configuration?.imagePlacement = .trailing
        menu.configuration?.imagePadding = Spacing.xs
        menu.configuration?.image = UIImage(systemName: "chevron.up.chevron.down",
                                            withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.caption2, weight: .semibold)))?
            .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        menu.configuration?.titleLineBreakMode = .byTruncatingTail
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        spinner.startAnimating()
        let looking = UILabel()
        looking.text = String(localized: "Looking up…")
        looking.font = .preferredFont(forTextStyle: .subheadline)
        looking.textColor = .secondaryLabel
        searching.addArrangedSubview(spinner)
        searching.addArrangedSubview(looking)
        searching.spacing = 2
        for view in [title, receiptSpacer(), value, menu, searching] { addArrangedSubview(view) }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func showText(_ text: String, color: UIColor = .label) {
        value.text = text
        value.textColor = color
        reveal(value)
    }

    func showPlan(_ row: ProposalPlanRow, onSelect: @escaping @MainActor (Plan?) -> Void) {
        switch row {
        case .fixed(let plan):
            showText(ProposalPlanRow.label(plan))
        case .pending(let choices, let selected):
            showMenu(ProposalPlanRow.label(selected), count: nil, primary: selected != nil, menu: ProposalMenus.plan(choices, selected: selected, onSelect: onSelect))
            menu.accessibilityIdentifier = "proposal-plan"
        }
    }

    func showPlace(_ row: ProposalPlaceRow, onSelect: @escaping @MainActor (Candidate?) -> Void) {
        menu.accessibilityIdentifier = nil
        switch row {
        case .searching: reveal(searching)
        case .fixed(let name, _): showText(name)
        case .unresolved: showText(String(localized: "To be confirmed"), color: .secondaryLabel)
        case .auto(let candidates, let selected):
            showMenu(selected?.name ?? String(localized: "No place"), count: nil, primary: selected != nil,
                     menu: ProposalMenus.place(candidates, selected: selected, onSelect: onSelect))
        case .multiple(let hintName, let candidates, let selected):
            showMenu(selected?.name ?? hintName, count: candidates.count, primary: true,
                     menu: ProposalMenus.place(candidates, selected: selected, onSelect: onSelect))
        }
    }

    private func showMenu(_ text: String, count: Int?, primary: Bool, menu items: UIMenu) {
        var label = AttributedString(text)
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.foregroundColor = primary ? .label : .secondaryLabel
        if let count {
            var suffix = AttributedString(" " + String(localized: "· \(count) options"))
            suffix.font = .preferredFont(forTextStyle: .subheadline)
            suffix.foregroundColor = .secondaryLabel
            label += suffix
        }
        menu.configuration?.attributedTitle = label
        menu.menu = items
        menu.accessibilityLabel = String(label.characters)
        reveal(menu)
    }

    private func reveal(_ shown: UIView) {
        for view in [value, menu, searching] as [UIView] { view.isHidden = view !== shown }
    }
}

final class ReceiptFixRow: UIStackView {
    private var onEdit: (() -> Void)?
    private var onRevise: (() -> Void)?
    private let edit = ReceiptFixRow.button(String(localized: "Edit"), symbol: "pencil", id: "receipt-edit")
    private let revise = ReceiptFixRow.button(String(localized: "Ask Musubi"), symbol: "sparkles", id: "receipt-revise")

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Spacing.m
        let label = UILabel()
        label.text = String(localized: "Something off?")
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.numberOfLines = 2
        edit.addAction(UIAction { [weak self] _ in self?.onEdit?() }, for: .primaryActionTriggered)
        revise.addAction(UIAction { [weak self] _ in self?.onRevise?() }, for: .primaryActionTriggered)
        let row = UIStackView(arrangedSubviews: [label, receiptSpacer(), edit, revise])
        row.spacing = Spacing.s
        row.alignment = .center
        addArrangedSubview(ChatCardParts.divider(inset: 0))
        addArrangedSubview(row)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(onEdit: (() -> Void)?, onRevise: (() -> Void)?) {
        self.onEdit = onEdit
        self.onRevise = onRevise
        edit.isHidden = onEdit == nil
        revise.isHidden = onRevise == nil
        isHidden = onEdit == nil && onRevise == nil
    }

    private static func button(_ title: String, symbol: String, id: String) -> UIButton {
        var configuration = UIButton.Configuration.glass()
        configuration.title = title
        configuration.image = MusubiIcon.uiImage(for: symbol)?.preparingThumbnail(of: CGSize(width: 16, height: 16))
        configuration.imagePadding = Spacing.xs
        configuration.cornerStyle = .capsule
        configuration.buttonSize = .small
        configuration.baseForegroundColor = .label
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        button.accessibilityIdentifier = id
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
}

private func receiptHandledLabel() -> UIStackView {
    let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill",
                                          withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.footnote, weight: .semibold))))
    icon.tintColor = .matcha
    let label = UILabel()
    label.font = .preferredFont(.footnote, weight: .semibold)
    label.textColor = .matcha
    icon.setContentHuggingPriority(.required, for: .horizontal)
    let row = UIStackView(arrangedSubviews: [icon, label, receiptSpacer()])
    row.spacing = Spacing.xs
    row.alignment = .center
    label.accessibilityIdentifier = "receipt-handled"
    return row
}

private func receiptSectionTitle(_ text: String) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .preferredFont(.footnote, weight: .semibold)
    label.textColor = .secondaryLabel
    return label
}

func receiptSpacer() -> UIView {
    let view = UIView()
    view.setContentHuggingPriority(.init(1), for: .horizontal)
    view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    return view
}
