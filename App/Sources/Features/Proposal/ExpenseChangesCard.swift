import LedgerDomain
import LedgerPersistence
import UIKit

struct ExpenseChangesCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var accepting = false
    var state: ProposalState
    var plan: Result<ExpenseChangePlan, Error>
    var onAccept: @MainActor (Set<Int>) -> Void
    var onDismiss: @MainActor () -> Void
    var onUndo: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ExpenseChangesCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ExpenseChangesCardConfiguration { self }
}

final class ExpenseChangesCardContentView: ChatCardContentView<ExpenseChangesCardConfiguration> {
    private let groupsStack = UIStackView()
    private let footerSlot = UIStackView()
    private var header = UIView()
    private var unselected: Set<Int> = []
    private var shownId: EntityID?

    override init(configuration: ExpenseChangesCardConfiguration) {
        super.init(configuration: configuration)
        groupsStack.axis = .vertical
        groupsStack.spacing = Spacing.s
        footerSlot.axis = .vertical
        card.stack.addArrangedSubview(header)
        card.stack.addArrangedSubview(groupsStack)
        card.stack.addArrangedSubview(footerSlot)
        apply()
    }

    override func apply() {
        if shownId != current.id {
            shownId = current.id
            unselected = []
        }
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.accepting
        switch current.plan {
        case .success(let plan): render(plan)
        case .failure(let error):
            replaceHeader(ChatCardParts.warning(NetworkFailure.message(error)))
            groupsStack.isHidden = true
            footerSlot.isHidden = true
        }
    }

    private var choosing: Bool { !current.readOnly && (current.state == .pending || current.state == .drafting) }

    private func render(_ plan: ExpenseChangePlan) {
        replaceHeader(ChatCardParts.header(String(localized: "Change \(plan.rows.count) expenses"), symbol: "pencil"))
        groupsStack.isHidden = false
        footerSlot.isHidden = false
        groupsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if current.state == .pending { groupsStack.addArrangedSubview(ChatCardParts.note(String(localized: "Applies after you confirm. You can undo it."))) }
        for kind in ExpenseChangeGroup.order {
            let rows = plan.rows.filter { $0.kind == kind }
            guard !rows.isEmpty else { continue }
            // The total counts only rows that will change or did.
            let counted = rows.filter { [.pending, .applied].contains(plan.status(of: $0.id)) && $0.problem == nil }
            groupsStack.addArrangedSubview(ExpenseChangeGroup.header(kind, rows: rows, counted: counted))
            for (offset, row) in rows.enumerated() {
                if offset > 0 { groupsStack.addArrangedSubview(ChatCardParts.divider(inset: 44)) }
                let view = ExpenseChangeRowView()
                view.onToggle = { [weak self] index in self?.toggle(index) }
                let note = ExpenseChangeGroup.note(row, plan.status(of: row.id))
                view.show(row, note: note, selectable: choosing && row.problem == nil, selected: !unselected.contains(row.id))
                groupsStack.addArrangedSubview(view)
            }
        }
        renderFooter(plan)
    }

    private func renderFooter(_ plan: ExpenseChangePlan) {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let selected = Set(plan.rows.filter { $0.problem == nil }.map(\.id)).subtracting(unselected)
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(String(localized: "Read-only"))
        case .pending, .drafting:
            pendingFooter(plan, selected: selected)
        case .accepted where plan.undone:
            ChatCardParts.note(String(localized: "Undone"))
        case .accepted:
            ChatCardParts.done(String(localized: "Changed \(plan.applied.count)"), trailing: undoButton())
        case .dismissed:
            ChatCardParts.note(String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.accepting { ChatCardParts.disableButtons(in: footer) }
        footerSlot.addArrangedSubview(footer)
    }

    private func pendingFooter(_ plan: ExpenseChangePlan, selected: Set<Int>) -> UIView {
        let accept = ChatCardParts.button(String(localized: "Confirm"), prominent: true) { [weak self] in self?.current.onAccept(selected) }
        accept.isEnabled = !selected.isEmpty
        let buttons = ChatCardParts.trailing([ChatCardParts.button(String(localized: "Cancel")) { [weak self] in self?.current.onDismiss() }, accept])
        guard let (currency, delta) = plan.mySpendDelta(selected: selected).first else { return buttons }
        let caption = UILabel()
        caption.text = String(localized: "Your actual spending")
        caption.font = .appPreferredFont(forTextStyle: .footnote)
        caption.textColor = .secondaryLabel
        let value = UILabel()
        value.text = ExpenseChangeGroup.signed(delta, currency)
        value.font = ExpenseChangeGroup.amountFont
        value.textColor = delta < 0 ? .matcha : .label
        let summary = UIStackView(arrangedSubviews: [caption, value])
        summary.axis = .vertical
        let row = UIStackView(arrangedSubviews: [summary, buttons])
        row.alignment = .center
        row.spacing = Spacing.s
        return row
    }

    private func undoButton() -> UIButton {
        let button = UIButton.capsule(.tint)
        button.configuration?.title = String(localized: "Undo")
        button.addAction(UIAction { [weak self] _ in self?.current.onUndo() }, for: .primaryActionTriggered)
        return button
    }

    private func toggle(_ index: Int) {
        if unselected.contains(index) { unselected.remove(index) } else { unselected.insert(index) }
        setNeedsUpdateProperties()
    }

    private func replaceHeader(_ next: UIView) {
        guard let index = card.stack.arrangedSubviews.firstIndex(of: header) else { return }
        header.removeFromSuperview()
        card.stack.insertArrangedSubview(next, at: index)
        header = next
    }
}
