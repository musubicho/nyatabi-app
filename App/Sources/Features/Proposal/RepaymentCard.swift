import LedgerDomain
import LedgerPersistence
import UIKit

struct RepaymentCardConfiguration: UIContentConfiguration {
    var id: EntityID
    var readOnly = false
    var footnote: String?
    var state: ProposalState
    var repayment: Result<RepaymentProposal.Resolved, Error>
    var names: [EntityID: String]
    var accepting: Bool
    var onAccept: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { RepaymentCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> RepaymentCardConfiguration { self }
}

final class RepaymentCardContentView: ChatCardContentView<RepaymentCardConfiguration> {
    private let accepting = UIStackView()
    private let parties = StreamingLabel(.headline)
    private let amount = StreamingLabel(.title3, weight: .bold)
    private let amountRow = UIStackView()
    private let note = StreamingLabel(.subheadline, color: .secondaryLabel)
    private let warningSlot = UIStackView()
    private let footerSlot = UIStackView()
    private var warningKey: String?
    private var footerKey: String?

    override init(configuration: RepaymentCardConfiguration) {
        super.init(configuration: configuration)
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let preparing = ChatCardParts.note(String(localized: "Preparing the expense…"))
        accepting.addArrangedSubview(spinner)
        accepting.addArrangedSubview(preparing)
        accepting.addArrangedSubview(UIView())
        accepting.spacing = Spacing.s
        accepting.alignment = .center
        accepting.isAccessibilityElement = true
        accepting.accessibilityLabel = preparing.text
        amount.font = UIFontMetrics(forTextStyle: .title3).appScaledFont(for: .monospacedDigitSystemFont(ofSize: AppTypography.baseFont(.title3).pointSize, weight: .bold))
        amount.setContentHuggingPriority(.required, for: .horizontal)
        amount.setContentCompressionResistancePriority(.required, for: .horizontal)
        amountRow.addArrangedSubview(parties)
        amountRow.addArrangedSubview(amount)
        amountRow.alignment = .center
        amountRow.spacing = Spacing.s
        warningSlot.axis = .vertical
        warningSlot.isHidden = true
        footerSlot.axis = .vertical
        let header = ChatCardParts.header(String(localized: "Repayment"), symbol: "arrow.left.arrow.right")
        for view in [accepting, header, amountRow, note, warningSlot, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        setNeedsUpdateProperties()
        updatePropertiesIfNeeded()
    }

    override func updateProperties() {
        super.updateProperties()
        card.alpha = current.state == .dismissed ? 0.55 : 1
        accepting.isHidden = !current.accepting
        card.isUserInteractionEnabled = !current.accepting
        let streams = current.state == .drafting
        for label in [parties, amount, note] { label.streams = streams }
        switch current.repayment {
        case .success(let repayment):
            amountRow.isHidden = false
            parties.setText(String(localized: "\(current.names[repayment.from] ?? "") → \(current.names[repayment.to] ?? "")"))
            amount.setText(repayment.amount.formatted)
            note.setText(repayment.note)
            note.isHidden = repayment.note?.isEmpty ?? true
            showWarning(nil)
        case .failure(let error):
            amountRow.isHidden = true
            note.isHidden = true
            showWarning(NetworkFailure.message(error))
        }
        renderFooter()
    }

    private func showWarning(_ text: String?) {
        guard text != warningKey else { return }
        warningKey = text
        warningSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        warningSlot.isHidden = text == nil
        if let text { warningSlot.addArrangedSubview(ChatCardParts.warning(text)) }
    }

    private func renderFooter() {
        let resolvable = (try? current.repayment.get()) != nil
        let key = "\(current.readOnly)-\(current.state)-\(resolvable)-\(current.accepting)-\(current.footnote ?? "")"
        guard key != footerKey else { return }
        footerKey = key
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let footer: UIView = switch current.state {
        case .pending where current.readOnly, .drafting where current.readOnly:
            ChatCardParts.note(current.footnote ?? String(localized: "Read-only"))
        case .pending, .drafting:
            ChatCardParts.trailing(
                [ChatCardParts.button(String(localized: "Not Now")) { [weak self] in self?.current.onDismiss() }]
                    + (resolvable ? [ChatCardParts.button(String(localized: "Record Repayment"), prominent: true) { [weak self] in self?.current.onAccept() }] : [])
            )
        case .accepted:
            ChatCardParts.noted(ChatCardParts.done(String(localized: "Repayment recorded")), current.footnote)
        case .dismissed:
            ChatCardParts.note(current.footnote ?? String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.accepting {
            for case let button as UIButton in (footer as? UIStackView)?.arrangedSubviews ?? [] { button.isEnabled = false }
        }
        footerSlot.addArrangedSubview(footer)
    }
}
