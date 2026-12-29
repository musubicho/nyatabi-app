import AgentClient
import UIKit

// 1–4 figures in equal columns between hairlines, as the import card's strip.
final class UICardStatsView: UIView, UICardNodeView {
    private let row = UIStackView()

    init() {
        super.init(frame: .zero)
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        let top = ChatCardParts.divider(inset: 0), bottom = ChatCardParts.divider(inset: 0)
        let column = UIStackView(arrangedSubviews: [top, row, bottom])
        column.axis = .vertical
        column.spacing = Spacing.s + 2
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        guard case .array(let items) = node.props["items"] else { return }
        while row.arrangedSubviews.count < items.count { row.addArrangedSubview(Self.cell()) }
        while row.arrangedSubviews.count > items.count { row.arrangedSubviews.last?.removeFromSuperview() }
        for (index, item) in items.enumerated() {
            guard let cell = row.arrangedSubviews[index] as? UIStackView, let value = cell.arrangedSubviews.first as? UILabel,
                  let label = cell.arrangedSubviews.last as? UILabel else { continue }
            value.attributedText = UICardText.content(item["value"], font: UICardText.number(.title3), color: .label) ?? UICardText.skeleton(value.font)
            label.text = UICardText.string(item["label"])
        }
    }

    private static func cell() -> UIStackView {
        let value = UILabel()
        value.font = UICardText.number(.title3)
        value.adjustsFontSizeToFitWidth = true
        value.minimumScaleFactor = 0.6
        let label = UILabel()
        label.font = .appPreferredFont(forTextStyle: .caption1)
        label.textColor = .secondaryLabel
        let cell = UIStackView(arrangedSubviews: [value, label])
        cell.axis = .vertical
        cell.alignment = .center
        cell.spacing = 2
        return cell
    }
}

// An expense from read_expenses: its category tile, merchant, time and total. Tapping opens it.
final class UICardExpenseView: UIControl, UICardNodeView {
    private let tile = IconTileView()
    private let merchant = UILabel()
    private let when = UILabel()
    private let amount = UILabel()
    private var id: String?
    private var actions = UICardActions()

    init() {
        super.init(frame: .zero)
        merchant.font = .appPreferredFont(forTextStyle: .body)
        when.font = .appPreferredFont(forTextStyle: .footnote)
        when.textColor = .secondaryLabel
        amount.font = UICardText.number(.body, weight: .regular, rounded: false)
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        amount.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [merchant, when])
        labels.axis = .vertical
        labels.spacing = 2
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [tile, labels, amount])
        row.alignment = .center
        row.spacing = Spacing.m
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        addAction(UIAction { [weak self] _ in
            guard let self, let id else { return }
            actions.openExpense(id)
        }, for: .primaryActionTriggered)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.5 : 1 } }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        let expense = node.props["expense"]
        id = expense?["id"]?.string
        actions = renderer.context.actions
        isEnabled = !renderer.context.drafting
        let category = expense?["category_id"]?.string, name = expense?["merchant"]?.string ?? ""
        tile.show(symbol: CategoryStyle.symbol(for: category, merchant: name), color: CategoryStyle.color(for: category))
        merchant.text = name
        when.text = Self.time(expense)
        let total = expense?["total"]
        amount.text = UICardText.money(total?["amount"]?.string, total?["currency"]?.string)
        accessibilityLabel = [merchant.text, when.text, amount.text].compactMap { $0 }.joined(separator: ", ")
    }

    // The clock time when the row has one, otherwise its day.
    private static func time(_ expense: AgentValue?) -> String? {
        let occurred = expense?["occurred_at"]?.string ?? ""
        if let t = occurred.firstIndex(of: "T"), occurred.distance(from: t, to: occurred.endIndex) >= 6 {
            return String(occurred[occurred.index(after: t)...].prefix(5))
        }
        return (expense?["local_date"]?.string ?? occurred).nilIfEmpty.flatMap { DayFormat.monthDay($0) ?? $0 }
    }
}

// A small bar or line chart of up to 31 points; the highlighted one is in the accent, the rest at 30%.
final class UICardChartView: UIView, UICardNodeView {
    private let plot = UICardChartPlot()
    private let labels = UIStackView()

    init() {
        super.init(frame: .zero)
        labels.distribution = .equalSpacing
        let column = UIStackView(arrangedSubviews: [plot, labels])
        column.axis = .vertical
        column.spacing = 3
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor), column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor), column.trailingAnchor.constraint(equalTo: trailingAnchor),
            plot.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        guard case .array(let items) = node.props["points"] else { return }
        let points: [Double] = items.map { item in
            guard case .number(let y) = item["y"] else { return 0 }
            return NSDecimalNumber(decimal: y).doubleValue
        }
        plot.points = points
        plot.kind = node.props["kind"]?.string ?? "bar"
        plot.selected = if case .number(let index) = node.props["highlight"] { NSDecimalNumber(decimal: index).intValue } else { nil }
        plot.setNeedsLayout()
        let names = items.map { UICardText.string($0["x"]) ?? "" }
        // Every label fits up to a week; past that only the first, the middle and the last.
        let shown = names.count <= 7 ? names : [names.first, names[names.count / 2], names.last].compactMap { $0 }
        labels.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for name in shown {
            let label = UILabel()
            label.text = name
            label.font = UICardText.number(.caption2, weight: .regular, rounded: false)
            label.textColor = .tertiaryLabel
            labels.addArrangedSubview(label)
        }
        accessibilityLabel = zip(names, points).map { "\($0) \($1.formatted())" }.joined(separator: ", ")
        isAccessibilityElement = true
    }
}

final class UICardChartPlot: UIView {
    private let marks = CAShapeLayer()
    private let highlight = CAShapeLayer()
    var points: [Double] = []
    var kind = "bar"
    var selected: Int?

    init() {
        super.init(frame: .zero)
        layer.addSublayer(marks)
        layer.addSublayer(highlight)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.setNeedsLayout() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let top = max(points.max() ?? 0, 0.0001)
        guard !points.isEmpty, bounds.width > 0 else { return }
        let accent = UIColor.tintColor.resolvedColor(with: traitCollection)
        let all = UIBezierPath(), picked = UIBezierPath()
        let gap: CGFloat = points.count > 14 ? 2 : 6
        let step = bounds.width / CGFloat(points.count)
        for (index, value) in points.enumerated() {
            let height = max(2, bounds.height * CGFloat(max(value, 0) / top))
            if kind == "line" {
                let point = CGPoint(x: step * (CGFloat(index) + 0.5), y: bounds.height - height)
                index == 0 ? all.move(to: point) : all.addLine(to: point)
                if index == selected { picked.append(UIBezierPath(arcCenter: point, radius: 3.5, startAngle: 0, endAngle: .pi * 2, clockwise: true)) }
            } else {
                let bar = UIBezierPath(roundedRect: CGRect(x: step * CGFloat(index) + gap / 2, y: bounds.height - height, width: step - gap, height: height),
                                       byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: 3, height: 3))
                (index == selected ? picked : all).append(bar)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.path = all.cgPath
        marks.fillColor = kind == "line" ? nil : accent.withAlphaComponent(0.3).cgColor
        marks.strokeColor = kind == "line" ? accent.cgColor : nil
        marks.lineWidth = 2
        marks.lineJoin = .round
        highlight.path = picked.cgPath
        highlight.fillColor = accent.cgColor
        CATransaction.commit()
    }
}

// An input or a bound setting as its value: the label, its note, and the value at the trailing edge (in full ink when the user changed it).
final class UICardValueRow: UIStackView, UICardNodeView {
    private let label = UILabel()
    private let note = UILabel()
    private let value = UILabel()

    init() {
        super.init(frame: .zero)
        alignment = .center
        spacing = Spacing.m
        isLayoutMarginsRelativeArrangement = true
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
        label.font = .appPreferredFont(forTextStyle: .body)
        label.numberOfLines = 0
        note.font = .appPreferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel
        note.numberOfLines = 0
        value.font = .appPreferredFont(forTextStyle: .subheadline)
        value.setContentCompressionResistancePriority(.required, for: .horizontal)
        value.setContentHuggingPriority(.required, for: .horizontal)
        let labels = UIStackView(arrangedSubviews: [label, note])
        labels.axis = .vertical
        labels.spacing = 2
        for view in [labels, value] { addArrangedSubview(view) }
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func update(_ node: CardSession.Node, _ renderer: UICardRenderer) {
        let (title, text, changed) = Self.describe(node, renderer.context)
        label.text = title
        note.text = UICardText.string(node.props["note"])
        note.isHidden = note.text == nil
        value.text = text
        value.textColor = changed ? .label : .secondaryLabel
        isAccessibilityElement = true
        accessibilityLabel = [title, text].joined(separator: ", ")
    }

    static func describe(_ node: CardSession.Node, _ context: UICardRenderer.Context) -> (String, String, Bool) {
        let label = UICardText.string(node.props["label"])
        if node.type == "Setting" {
            let id = node.props["id"]?.string ?? ""
            let change = context.changes[id]
            return (label ?? SettingsLabels.title(id), SettingsLabels.value(id, change?.to ?? context.settings[id]), change != nil)
        }
        let raw = node.props["value"]
        let text: String = switch node.type {
        case "Picker":
            if case .array(let options) = node.props["options"], let match = options.first(where: { $0["value"] == raw }) {
                UICardText.string(match["label"]) ?? ""
            } else { UICardText.string(raw) ?? "—" }
        case "Stepper": [UICardText.string(raw), UICardText.string(node.props["unit"])].compactMap { $0 }.joined(separator: " ")
        case "DatePicker": raw?.string.map { DayFormat.monthDay($0) ?? $0 } ?? "—"
        default: UICardText.string(raw)?.nilIfEmpty ?? "—"
        }
        return (label ?? "", text, false)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
