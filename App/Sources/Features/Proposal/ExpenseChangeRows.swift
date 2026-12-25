import LedgerDomain
import LedgerPersistence
import UIKit

enum ExpenseChangeGroup {
    static let order: [ExpenseChangeRow.Kind] = [.reimburse, .unreimburse, .update, .refund, .cashback, .move, .delete, .deleteTransfer]

    static func title(_ kind: ExpenseChangeRow.Kind, rows: [ExpenseChangeRow]) -> String {
        let count = rows.count
        switch kind {
        case .refund: return String(localized: "Refund · \(count)")
        case .move:
            let targets = Set(rows.compactMap(\.targetLedger))
            if targets.count == 1, let target = targets.first { return String(localized: "Move to “\(target)” · \(count)") }
            return String(localized: "Move to another ledger · \(count)")
        default: return title(kind, count: count)
        }
    }

    private static func title(_ kind: ExpenseChangeRow.Kind, count: Int) -> String {
        switch kind {
        case .refund, .move: ""
        case .reimburse: String(localized: "Mark reimbursed · \(count)")
        case .unreimburse: String(localized: "Remove reimbursed mark · \(count)")
        case .update: String(localized: "Edit · \(count)")
        case .cashback: String(localized: "Cashback · \(count)")
        case .delete: String(localized: "Delete · \(count)")
        case .deleteTransfer: String(localized: "Delete repayment · \(count)")
        }
    }

    static func header(_ kind: ExpenseChangeRow.Kind, rows: [ExpenseChangeRow], counted: [ExpenseChangeRow]) -> UIView {
        let title = UILabel()
        title.text = self.title(kind, rows: rows)
        title.font = .preferredFont(.subheadline, weight: .semibold)
        var views: [UIView] = [title]
        let amounts = counted.compactMap(\.amount)
        if kind == .reimburse, let currency = amounts.first?.currency, amounts.allSatisfy({ $0.currency == currency }) {
            let spacer = UIView()
            spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let total = UILabel()
            total.text = String(localized: "Total \(Money(minor: amounts.reduce(0) { $0 + $1.minor }, currency: currency).formatted)")
            total.font = .appPreferredFont(forTextStyle: .footnote)
            total.textColor = .matcha
            views += [spacer, total]
        }
        let row = UIStackView(arrangedSubviews: views)
        row.alignment = .firstBaseline
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.s, leading: 0, bottom: 0, trailing: 0)
        return row
    }

    static var amountFont: UIFont {
        let base = UIFont.preferredFont(.body, weight: .semibold)
        let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return UIFont(descriptor: rounded.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                                                                                 UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]]),
                      size: base.pointSize)
    }

    // Why a row did not or will not change; nil when it reads as planned.
    static func note(_ row: ExpenseChangeRow, _ status: ExpenseChangePlan.RowStatus) -> ExpenseChangeRowView.Note? {
        switch status {
        case .pending: row.problem.map { .problem(problem($0)) }
        case .applied, .undone: nil
        case .notChosen: .quiet(String(localized: "Left as it was"))
        case .skipped(let problem): .problem(Self.problem(problem))
        case .notUndone: .problem(String(localized: "Changed since, so this one was not undone"))
        }
    }

    private static func problem(_ problem: ExpenseChangesProposal.Problem) -> String {
        switch problem {
        case .changed: String(localized: "Changed since, so this one was not changed")
        case .invalid: String(localized: "This change couldn't be applied")
        case .detail: String(localized: "Its item split can't be kept here; change it in the app")
        case .payers: String(localized: "Several people paid this bill; record the refund in the app")
        case .target: String(localized: "That ledger is done or read-only")
        }
    }

    static func signed(_ minor: Int64, _ currency: String) -> String {
        let text = Money(minor: abs(minor), currency: currency).formatted
        return minor < 0 ? "−" + text : minor > 0 ? "+" + text : text
    }

    static func detail(_ row: ExpenseChangeRow) -> String {
        let day = row.occurredAt?.formatted(.dateTime.month().day())
        let what: String? = switch row.kind {
        case .reimburse: row.wholeBill ? String(localized: "Whole bill") : String(localized: "Your share")
        case .unreimburse: String(localized: "Back to paid by you")
        case .update:
            if let before = row.before, let after = row.amount, before != after {
                [before.formatted + " → " + after.formatted, shareChange(row)].compactMap { $0 }.joined(separator: " · ")
            } else {
                shareChange(row) ?? String(localized: "Details edited")
            }
        case .cashback: String(localized: "On your card")
        case .refund:
            if let before = row.before, let refund = row.amount, refund.currency == before.currency {
                [before.formatted + " → " + Money(minor: before.minor - refund.minor, currency: before.currency).formatted, shareChange(row)].compactMap { $0 }.joined(separator: " · ")
            } else {
                shareChange(row)
            }
        case .move: row.targetLedger.map { String(localized: "To “\($0)”") }
        case .delete, .deleteTransfer: nil
        }
        return [day, what].compactMap { $0 }.joined(separator: " · ")
    }

    private static func shareChange(_ row: ExpenseChangeRow) -> String? {
        guard let before = row.myShareBefore, let after = row.myShareAfter, before != after else { return nil }
        return String(localized: "Your share \(signed(after - before, row.currency))")
    }
}

final class ExpenseChangeRowView: UIView {
    enum Note: Equatable {
        case problem(String)
        case quiet(String)
    }

    var onToggle: ((Int) -> Void)?
    private let tile = IconTileView()
    private let title = UILabel()
    private let detail = UILabel()
    private let amount = UILabel()
    private let check: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .title3, scale: .medium)
        configuration.contentInsets = .zero
        return UIButton(configuration: configuration)
    }()
    private var index = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .preferredFont(.body, weight: .medium)
        title.numberOfLines = 2
        detail.font = .appPreferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        amount.font = ExpenseChangeGroup.amountFont
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        amount.setContentHuggingPriority(.required, for: .horizontal)
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        check.addAction(UIAction { [weak self] _ in self.map { $0.onToggle?($0.index) } }, for: .primaryActionTriggered)
        check.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([check.widthAnchor.constraint(equalToConstant: 36), check.heightAnchor.constraint(equalToConstant: 44)])
        let row = UIStackView(arrangedSubviews: [tile, text, amount, check])
        row.alignment = .center
        row.spacing = Spacing.m
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.xs),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ row: ExpenseChangeRow, note: Note?, selectable: Bool, selected: Bool) {
        index = row.id
        if row.kind == .deleteTransfer {
            tile.show(symbol: "arrow.left.arrow.right", color: .tintColor)
        } else {
            tile.show(symbol: CategoryStyle.symbol(for: row.category, merchant: row.title), color: CategoryStyle.color(for: row.category))
        }
        let struck = (row.kind == .delete || row.kind == .deleteTransfer) && note == nil
        title.attributedText = NSAttributedString(string: row.title, attributes: struck ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue] : [:])
        switch note {
        case .problem(let text):
            detail.text = text
            detail.textColor = .orange
        case .quiet(let text):
            detail.text = text
            detail.textColor = .secondaryLabel
        case nil:
            detail.text = ExpenseChangeGroup.detail(row)
            detail.textColor = .secondaryLabel
        }
        amount.text = row.amount?.formatted
        amount.textColor = row.kind == .reimburse || row.kind == .refund ? .matcha : .label
        check.isHidden = !selectable
        check.configuration?.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.configuration?.baseForegroundColor = selected ? .tintColor : .secondaryLabel
        check.accessibilityLabel = selected ? String(localized: "Leave “\(row.title)” as it is") : String(localized: "Include “\(row.title)”")
        alpha = note == nil ? 1 : 0.6
    }
}
