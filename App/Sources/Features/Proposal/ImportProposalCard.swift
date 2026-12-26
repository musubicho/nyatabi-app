import LedgerDomain
import LedgerPersistence
import UIKit

// A propose_import card: where the file's rows go, what they add up to, the rows left out, and one tap to import them all.
struct ImportProposalCardConfiguration: UIContentConfiguration {
    struct Summary {
        // "New trip · Osaka", "Into Tokyo".
        let target: String
        let counts: String
        let totals: String
        let dates: String?
        let people: String?
        // Every row left out, listed apart so a long file's rows never push them past the detail limit.
        let skipped: [String]
        let details: [String]
    }

    var summary: Result<Summary, Error>
    var state: ProposalState
    var readOnly = false
    var importing: Bool
    var expanded: Bool
    var onImport: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void
    var onToggle: @MainActor () -> Void
    var onOpen: (@MainActor () -> Void)?

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ImportProposalCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ImportProposalCardConfiguration { self }

    static let detailLimit = 40

    static func summary(_ proposal: ImportProposal, ledgerName: String?) -> Summary {
        let target = if let new = proposal.newLedger {
            new.isTrip ? String(localized: "New trip · \(new.name)") : String(localized: "New ledger · \(new.name)")
        } else {
            String(localized: "Into \(ledgerName ?? String(localized: "this ledger"))")
        }
        var totals: [String: Decimal] = [:]
        for entry in proposal.expenses { totals[entry.value.currency.uppercased(), default: 0] += Decimal(string: entry.value.amount) ?? 0 }
        let days = proposal.expenses.compactMap { $0.value.occurredAt.map { String($0.prefix(10)) } } + proposal.plans.compactMap(\.value.startDate)
        let people = proposal.newLedger.map { new in ([new.myName].compactMap { $0 } + new.members).joined(separator: ", ") }
        let expenseCount = proposal.expenses.count, planCount = proposal.plans.count
        let counts = [expenseCount > 0 ? String(localized: "\(expenseCount) expenses") : nil, planCount > 0 ? String(localized: "\(planCount) plans") : nil]
            .compactMap { $0 }.joined(separator: " · ")
        let row = { (entry: Int?) in entry.map { String(localized: "Row \($0)") } }
        let details = proposal.expenses.map { entry in
            [row(entry.row), entry.value.occurredAt.map { String($0.prefix(10)) }, entry.value.merchant,
             "\(entry.value.currency.uppercased()) \(entry.value.amount)", entry.value.payer].compactMap { $0 }.joined(separator: " · ")
        } + proposal.plans.map { entry in
            [row(entry.row), entry.value.startDate, entry.value.title].compactMap { $0 }.joined(separator: " · ")
        }
        return Summary(
            target: target, counts: counts,
            totals: totals.keys.sorted().map { (totals[$0] ?? 0).formatted(.currency(code: $0)) }.joined(separator: " · "),
            dates: days.min().flatMap { first in days.max().map { first == $0 ? first : "\(first) – \($0)" } },
            people: people, skipped: proposal.unrecognized.map { String(localized: "Row \($0.row) skipped · \($0.reason)") }, details: details)
    }
}

final class ImportProposalCardContentView: ChatCardContentView<ImportProposalCardConfiguration> {
    private let bodySlot = UIStackView()
    private let footerSlot = UIStackView()

    override init(configuration: ImportProposalCardConfiguration) {
        super.init(configuration: configuration)
        bodySlot.axis = .vertical
        bodySlot.spacing = Spacing.s
        footerSlot.axis = .vertical
        let header = ChatCardParts.header(String(localized: "Import"), symbol: "tablecells")
        for view in [header, bodySlot, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.importing
        bodySlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch current.summary {
        case .success(let summary): render(summary)
        case .failure(let error): bodySlot.addArrangedSubview(ChatCardParts.warning(NetworkFailure.message(error)))
        }
        renderFooter()
    }

    private func render(_ summary: ImportProposalCardConfiguration.Summary) {
        bodySlot.addArrangedSubview(label(summary.target, style: .subheadline, color: .secondaryLabel))
        bodySlot.addArrangedSubview(label(summary.counts, style: .headline))
        let facts = [summary.totals, summary.dates, summary.people].compactMap { $0 }.filter { !$0.isEmpty }
        for fact in facts { bodySlot.addArrangedSubview(label(fact, style: .subheadline)) }
        if !summary.skipped.isEmpty {
            let count = summary.skipped.count
            let text = current.state == .accepted ? String(localized: "\(count) rows skipped") : String(localized: "\(count) rows will be skipped")
            bodySlot.addArrangedSubview(ChatCardParts.warning(text))
        }
        let toggle = ChatCardParts.button(current.expanded ? String(localized: "Hide Rows") : String(localized: "Show Rows"), identifier: "import-rows") { [weak self] in
            self?.current.onToggle()
        }
        bodySlot.addArrangedSubview(ChatCardParts.trailing([toggle]))
        guard current.expanded else { return }
        for line in summary.skipped { bodySlot.addArrangedSubview(label(line, style: .footnote, color: .secondaryLabel)) }
        let shown = summary.details.prefix(ImportProposalCardConfiguration.detailLimit)
        for line in shown { bodySlot.addArrangedSubview(label(line, style: .footnote)) }
        if summary.details.count > shown.count {
            bodySlot.addArrangedSubview(label(String(localized: "and \(summary.details.count - shown.count) more"), style: .footnote, color: .secondaryLabel))
        }
    }

    private func label(_ text: String, style: UIFont.TextStyle, color: UIColor = .label) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textColor = color
        label.text = text
        return label
    }

    private func renderFooter() {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let valid = (try? current.summary.get()) != nil
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(String(localized: "Read-only"))
        case .pending, .drafting:
            ChatCardParts.trailing(
                [ChatCardParts.button(String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() }]
                    + (valid ? [ChatCardParts.button(String(localized: "Import"), prominent: true, identifier: "import-accept") { [weak self] in self?.current.onImport() }] : [])
            )
        case .accepted:
            accepted()
        case .dismissed:
            ChatCardParts.note(String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.importing {
            for case let button as UIButton in (footer as? UIStackView)?.arrangedSubviews ?? [] { button.isEnabled = false }
        }
        footerSlot.addArrangedSubview(footer)
    }

    private func accepted() -> UIView {
        let done = ChatCardParts.done(String(localized: "Imported"))
        guard let open = current.onOpen else { return done }
        let stack = UIStackView(arrangedSubviews: [done, ChatCardParts.trailing([ChatCardParts.button(String(localized: "Open Ledger"), identifier: "import-open") { open() }])])
        stack.axis = .vertical
        stack.spacing = Spacing.s
        return stack
    }
}
