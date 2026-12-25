import LedgerDomain
import LedgerPersistence
import UIKit

struct ExpenseBackfillCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var accepting = false
    var state: ProposalState
    var card: Result<ExpenseBackfillCard, Error>
    // Once accepted: the amount each recorded stay became.
    var recorded: [Int: Money] = [:]
    var onAccept: @MainActor ([ExpenseBackfillEntry]) -> Void
    var onDismiss: @MainActor () -> Void
    var onUndo: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ExpenseBackfillCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ExpenseBackfillCardConfiguration { self }
}

// What the user typed, kept per card so a reused cell or a refresh never loses it.
@MainActor private enum BackfillDrafts {
    struct Draft {
        var amounts: [Int: String] = [:]
        var places: [Int: Int?] = [:]
        var skipped: Set<Int> = []
    }

    static var byCard: [EntityID: Draft] = [:]
}

final class ExpenseBackfillCardContentView: ChatCardContentView<ExpenseBackfillCardConfiguration> {
    private let rowsStack = UIStackView()
    private let footerSlot = UIStackView()
    private var header = UIView()
    private var rowViews: [ExpenseBackfillRowView] = []
    private var builtFor: ProposalState?

    override init(configuration: ExpenseBackfillCardConfiguration) {
        super.init(configuration: configuration)
        rowsStack.axis = .vertical
        rowsStack.spacing = Spacing.s
        footerSlot.axis = .vertical
        card.stack.addArrangedSubview(header)
        card.stack.addArrangedSubview(rowsStack)
        card.stack.addArrangedSubview(footerSlot)
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    private var draft: BackfillDrafts.Draft {
        get { BackfillDrafts.byCard[current.id] ?? .init() }
        set { BackfillDrafts.byCard[current.id] = newValue }
    }

    private var choosing: Bool { !current.readOnly && current.state == .pending }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.accepting
        switch current.card {
        case .success(let backfill): render(backfill)
        case .failure(let error):
            replaceHeader(ChatCardParts.warning(NetworkFailure.message(error)))
            rowsStack.isHidden = true
            footerSlot.isHidden = true
        }
    }

    private func place(_ index: Int, _ stay: ExpenseBackfillProposal.Stay) -> Int? {
        draft.places[index] ?? (stay.places.isEmpty ? nil : 0)
    }

    private func render(_ backfill: ExpenseBackfillCard) {
        replaceHeader(ChatCardParts.header(String(localized: "Add what you didn't record"), symbol: "figure.walk"))
        rowsStack.isHidden = false
        footerSlot.isHidden = false
        let stays = backfill.proposal.stays
        if rowViews.count != stays.count || builtFor != current.state {
            builtFor = current.state
            rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            rowViews = stays.indices.map { offset in
                if offset > 0 { rowsStack.addArrangedSubview(ChatCardParts.divider(inset: 44)) }
                let view = ExpenseBackfillRowView()
                view.onToggle = { [weak self] index in self?.toggle(index) }
                view.onAmount = { [weak self] index, raw in self?.typed(index, raw) }
                view.onPlace = { [weak self] index, place in self?.pick(index, place) }
                rowsStack.addArrangedSubview(view)
                return view
            }
            if choosing { rowsStack.addArrangedSubview(ChatCardParts.note(String(localized: "You paid, split evenly, like adding one yourself. Change the split on the expense afterwards."))) }
            if let recorded = recordedLine(backfill.proposal.recorded) { rowsStack.addArrangedSubview(recorded) }
        }
        let outcome = backfill.proposal.outcome
        let created = Set(outcome?.created.map(\.stay) ?? [])
        for (index, stay) in stays.enumerated() {
            let result: (String, Bool)? = switch current.state {
            case .accepted where created.contains(index) && outcome?.undone == true:
                outcome?.undoSkipped.contains(index) == true ? (String(localized: "Changed since, kept"), true) : (String(localized: "Undone"), false)
            case .accepted where created.contains(index):
                (current.recorded[index].map { String(localized: "Recorded \($0.formatted)") } ?? String(localized: "Recorded"), true)
            case .accepted: (String(localized: "Not recorded"), false)
            default: nil
            }
            rowViews[index].show(.init(stay: stay, index: index, place: place(index, stay), amount: draft.amounts[index] ?? "", currency: backfill.proposal.currency,
                                       selected: !draft.skipped.contains(index), editable: choosing, result: result))
        }
        renderFooter(backfill)
    }

    private func recordedLine(_ recorded: [ExpenseBackfillProposal.Recorded]) -> UIView? {
        guard !recorded.isEmpty else { return nil }
        let items = recorded.prefix(3).map { item in
            [item.merchant, Money(parsing: item.amount, currency: item.currency)?.formatted].compactMap { $0 }.joined(separator: " ")
        }
        let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        icon.tintColor = .matcha
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote)
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let label = ChatCardParts.note(String(localized: "Already recorded \(recorded.count): \(items.joined(separator: ", "))"))
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = Spacing.xs
        row.alignment = .firstBaseline
        return row
    }

    private func entries(_ backfill: ExpenseBackfillCard) -> [ExpenseBackfillEntry] {
        backfill.proposal.stays.enumerated().compactMap { index, stay in
            guard !draft.skipped.contains(index), let raw = draft.amounts[index], (Decimal(string: raw) ?? 0) > 0 else { return nil }
            return ExpenseBackfillEntry(stay: index, place: place(index, stay), amount: raw)
        }
    }

    private func renderFooter(_ backfill: ExpenseBackfillCard) {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly: ChatCardParts.note(String(localized: "Read-only"))
        case .pending, .drafting: pendingFooter(backfill)
        case .accepted where backfill.proposal.outcome?.undone == true: ChatCardParts.note(String(localized: "Undone"))
        case .accepted: ChatCardParts.done(String(localized: "Recorded \(backfill.proposal.outcome?.created.count ?? 0)"), trailing: undoButton())
        case .dismissed: ChatCardParts.note(String(localized: "Dismissed"))
        }
        if current.accepting { ChatCardParts.disableButtons(in: footer) }
        footerSlot.addArrangedSubview(footer)
    }

    private func pendingFooter(_ backfill: ExpenseBackfillCard) -> UIView {
        let chosen = entries(backfill)
        let accept = ChatCardParts.button(String(localized: "Record \(chosen.count)"), prominent: true) { [weak self] in self?.current.onAccept(chosen) }
        accept.isEnabled = !chosen.isEmpty
        let buttons = ChatCardParts.trailing([ChatCardParts.button(String(localized: "Cancel")) { [weak self] in self?.current.onDismiss() }, accept])
        let total = chosen.compactMap { Money(parsing: $0.amount, currency: backfill.proposal.currency)?.minor }.reduce(0, +)
        guard total > 0 else { return buttons }
        let caption = UILabel()
        caption.text = String(localized: "Total")
        caption.font = .appPreferredFont(forTextStyle: .footnote)
        caption.textColor = .secondaryLabel
        let value = UILabel()
        value.text = Money(minor: total, currency: backfill.proposal.currency).formatted
        value.font = ExpenseChangeGroup.amountFont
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
        if draft.skipped.contains(index) { draft.skipped.remove(index) } else { draft.skipped.insert(index) }
        setNeedsUpdateProperties()
    }

    // Typing an amount means the stay is wanted, so it is ticked again.
    private func typed(_ index: Int, _ raw: String) {
        draft.amounts[index] = raw
        if !raw.isEmpty { draft.skipped.remove(index) }
        if case .success(let backfill) = current.card { renderFooter(backfill) }
    }

    private func pick(_ index: Int, _ place: Int?) {
        draft.places[index] = .some(place)
        setNeedsUpdateProperties()
    }

    private func replaceHeader(_ next: UIView) {
        guard let index = card.stack.arrangedSubviews.firstIndex(of: header) else { return }
        header.removeFromSuperview()
        card.stack.insertArrangedSubview(next, at: index)
        header = next
    }
}
