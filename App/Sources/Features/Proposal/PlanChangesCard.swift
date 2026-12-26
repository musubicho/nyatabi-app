import LedgerDomain
import LedgerPersistence
import UIKit

struct PlanChangesCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var footnote: String?
    var accepting = false
    var state: ProposalState
    var proposal: Result<PlanChangeProposal, Error>
    var plans: [Plan]
    var onAccept: @MainActor ([Int]) -> Void
    var onDismiss: @MainActor () -> Void
    var onOpen: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { PlanChangesCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> PlanChangesCardConfiguration { self }
}

final class PlanChangesCardContentView: ChatCardContentView<PlanChangesCardConfiguration> {
    private let rowsStack = UIStackView()
    private let footerSlot = UIStackView()
    private var header = UIView()
    private var rows: [PlanChangeRowView] = []
    private var unselected: Set<Int> = []
    private var shownId: EntityID?
    private var footerKey: String?

    override init(configuration: PlanChangesCardConfiguration) {
        super.init(configuration: configuration)
        rowsStack.axis = .vertical
        footerSlot.axis = .vertical
        card.stack.addArrangedSubview(header)
        card.stack.addArrangedSubview(rowsStack)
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
        switch current.proposal {
        case .success(let proposal):
            render(proposal)
        case .failure(let error):
            replace(&header, with: ChatCardParts.warning(NetworkFailure.message(error)))
            rowsStack.isHidden = true
            footerSlot.isHidden = true
            footerKey = nil
        }
    }

    private func render(_ proposal: PlanChangeProposal) {
        let changes = proposal.changes
        let title = String(localized: "Plan changes · \(changes.count)")
        if let existing = header as? CardHeaderView { existing.show(title, symbol: "calendar.badge.clock") } else { replace(&header, with: ChatCardParts.header(title, symbol: "calendar.badge.clock")) }
        rowsStack.isHidden = false
        footerSlot.isHidden = false
        while rows.count < changes.count {
            let row = PlanChangeRowView()
            row.onToggle = { [weak self] index in self?.toggle(index) }
            rows.append(row)
        }
        let shown = rowsStack.arrangedSubviews.filter { $0 is PlanChangeRowView }.count
        if changes.count < shown {
            rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        let kept = rowsStack.arrangedSubviews.filter { $0 is PlanChangeRowView }.count
        for index in kept..<max(kept, changes.count) {
            if index > 0 { rowsStack.addArrangedSubview(ChatCardParts.divider(inset: 44)) }
            rowsStack.addArrangedSubview(rows[index])
            if current.state == .drafting, index >= shown, window != nil { fadeIn(rows[index]) } else { rows[index].alpha = 1 }
        }
        let matching = current.state == .pending || current.state == .drafting
        for (index, change) in changes.enumerated() {
            let plan = matching ? change.match(in: current.plans) : nil
            let key = Self.key(change.plan)
            let kind = plan?.kind ?? current.plans.first { Self.key($0.title) == key }?.kind
            rows[index].streams = current.state == .drafting
            rows[index].show(change, index: index, kind: kind ?? .other, detail: Self.detail(change, plan: plan),
                             selectable: !current.readOnly && (current.state == .pending || current.state == .drafting), selected: !unselected.contains(index))
        }
        renderFooter(count: changes.count - unselected.count)
    }

    private func renderFooter(count: Int) {
        let key = "\(current.readOnly)-\(current.state)-\(count)-\(current.footnote ?? "")-\(current.accepting)"
        guard key != footerKey else { return }
        footerKey = key
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(current.footnote ?? String(localized: "Read-only"))
        case .pending, .drafting:
            ChatCardParts.trailing([
                ChatCardParts.button(String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() },
                {
                    let accept = ChatCardParts.button(String(localized: "Apply \(count)"), prominent: true) { [weak self] in
                        guard let self, case .success(let proposal) = current.proposal else { return }
                        current.onAccept(proposal.changes.indices.filter { !self.unselected.contains($0) })
                    }
                    accept.isEnabled = count > 0
                    return accept
                }(),
            ])
        case .accepted:
            ChatCardParts.noted(ChatCardParts.done(String(localized: "Updated"), trailing: ChatCardParts.button(String(localized: "Open Plans")) { [weak self] in self?.current.onOpen() }),
                                current.footnote)
        case .dismissed:
            ChatCardParts.note(current.footnote ?? String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.accepting { ChatCardParts.disableButtons(in: footer) }
        footerSlot.addArrangedSubview(footer)
    }

    private func toggle(_ index: Int) {
        if unselected.contains(index) { unselected.remove(index) } else { unselected.insert(index) }
        setNeedsUpdateProperties()
    }

    private func replace(_ view: inout UIView, with next: UIView) {
        guard let index = card.stack.arrangedSubviews.firstIndex(of: view) else { return }
        view.removeFromSuperview()
        card.stack.insertArrangedSubview(next, at: index)
        view = next
    }

    private static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func detail(_ change: PlanChangeProposal.Change, plan: Plan?) -> String {
        switch change.action {
        case .reschedule:
            let after = plan.map { change.applied(to: $0) }
            let from = plan.map { when($0.startDate, $0.startTime) } ?? ""
            let to = when(after?.startDate ?? change.startDate, after?.startTime ?? change.startTime)
            return from.isEmpty ? String(localized: "Move to \(to)") : "\(from) → \(to)"
        case .cancel: return String(localized: "Cancel plan")
        case .restore: return String(localized: "Restore")
        case .editNote:
            let note = (change.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return note.isEmpty ? String(localized: "Clear note") : String(localized: "Note: \(note)")
        case .relocate: return String(localized: "Place: \(change.placeHint.map { [$0.name, $0.branch].compactMap { $0 }.joined(separator: " ") } ?? "")")
        case .addAlternative: return String(localized: "Add backup: \(change.title ?? "")")
        case .swapAlternative: return String(localized: "Switch to \(change.alternative ?? "")")
        }
    }

    static func when(_ date: String?, _ time: String?) -> String {
        let day = date.map { date -> String in
            let parts = date.split(separator: "-").compactMap { Int($0) }
            return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
        }
        return [day, time].compactMap { $0 }.joined(separator: " ")
    }
}

private final class PlanChangeRowView: UIView {
    var onToggle: ((Int) -> Void)?
    var streams = false {
        didSet { title.streams = streams; detail.streams = streams }
    }
    private let tile = IconTileView()
    private let title = StreamingLabel(.body, weight: .semibold)
    private let detail = StreamingLabel(.footnote, color: .secondaryLabel)
    private let check: UIButton = {
        var configuration = UIButton.Configuration.plain()
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .title3, scale: .medium)
        configuration.contentInsets = .zero
        return UIButton(configuration: configuration)
    }()
    private var index = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        let text = UIStackView(arrangedSubviews: [title, detail])
        text.axis = .vertical
        text.spacing = 2
        check.addAction(UIAction { [weak self] _ in self.map { $0.onToggle?($0.index) } }, for: .primaryActionTriggered)
        check.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([check.widthAnchor.constraint(equalToConstant: 44), check.heightAnchor.constraint(equalToConstant: 44)])
        let row = UIStackView(arrangedSubviews: [tile, text, check])
        row.alignment = .top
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

    func show(_ change: PlanChangeProposal.Change, index: Int, kind: PlanKind, detail text: String, selectable: Bool, selected: Bool) {
        self.index = index
        tile.show(plan: kind)
        title.setText(change.plan)
        detail.setText(text)
        check.isHidden = !selectable
        check.alpha = streams ? 0 : 1
        check.isUserInteractionEnabled = !streams
        check.configuration?.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        check.configuration?.baseForegroundColor = selected ? .tintColor : .secondaryLabel
        check.accessibilityLabel = selected ? String(localized: "Don't change “\(change.plan)”") : String(localized: "Select the change to “\(change.plan)”")
    }
}
