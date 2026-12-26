import LedgerDomain
import LedgerPersistence
import UIKit

// A propose_action card: what one tap will do to which ledger, and the button that does it. A card whose action this
// user cannot run says why and has no button.
struct ActionCardConfiguration: UIContentConfiguration {
    var title: String
    var symbol: String
    var lines: [String]
    var blocked: String?
    var button: String
    var doneText: String
    // Export and the links run again from an answered card.
    var again: String?
    var state: ProposalState
    var running: Bool
    var onRun: @MainActor () -> Void
    var onDismiss: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView { ChatCardParts.unanimated { ActionCardContentView(configuration: self) } }
    func updated(for state: UIConfigurationState) -> ActionCardConfiguration { self }

    // Why this user cannot run the action on this ledger now, or nil. The harness checked the action against the ledger when
    // it made the card; this covers who the user is and what changed since. viewOnly: removed from a shared ledger.
    static func blocked(_ proposal: ActionProposal, ledger: Ledger?, isOwner: Bool, viewOnly: Bool, sampleData: Bool) -> String? {
        guard let ledger else { return String(localized: "This ledger is no longer available.") }
        let completed = ledger.archivedAt != nil
        let links: Set<ActionProposal.Action> = [.inviteLink, .shareItinerary, .stopItineraryShares]
        if viewOnly, proposal.action != .exportExcel { return String(localized: "You can only view this ledger now.") }
        if proposal.needsOwner, !isOwner {
            return ledger.isTrip ? String(localized: "Only the trip's creator can do this.") : String(localized: "Only the ledger's creator can do this.")
        }
        if proposal.action == .markDone, completed { return String(localized: "It's already done.") }
        if proposal.action == .reopen, !completed { return String(localized: "It's already open.") }
        if links.contains(proposal.action), completed { return String(localized: "Reopen it first.") }
        if proposal.action == .shareItinerary || proposal.action == .stopItineraryShares, sampleData {
            return String(localized: "Itinerary links aren't available with sample data.")
        }
        return nil
    }
}

final class ActionCardContentView: ChatCardContentView<ActionCardConfiguration> {
    private let header = CardHeaderView()
    private let bodySlot = UIStackView()
    private let footerSlot = UIStackView()

    override init(configuration: ActionCardConfiguration) {
        super.init(configuration: configuration)
        bodySlot.axis = .vertical
        bodySlot.spacing = Spacing.xs
        footerSlot.axis = .vertical
        for view in [header, bodySlot, footerSlot] { card.stack.addArrangedSubview(view) }
        apply()
    }

    override func apply() {
        setDrafting(current.state == .drafting)
        card.alpha = current.state == .dismissed ? 0.55 : 1
        card.isUserInteractionEnabled = !current.running
        header.show(current.title, symbol: current.symbol)
        bodySlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for line in current.lines {
            let label = UILabel()
            label.font = .preferredFont(forTextStyle: .subheadline)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .secondaryLabel
            label.numberOfLines = 0
            label.text = line
            bodySlot.addArrangedSubview(label)
        }
        if let blocked = current.blocked, current.state == .pending || current.state == .drafting {
            bodySlot.addArrangedSubview(ChatCardParts.warning(blocked))
        }
        renderFooter()
    }

    private func renderFooter() {
        footerSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let run: @MainActor @Sendable () -> Void = { [weak self] in self?.current.onRun() }
        let footer: UIView = switch current.state {
        case .pending, .drafting:
            ChatCardParts.trailing(
                [ChatCardParts.button(String(localized: "Not Now"), identifier: "action-dismiss") { [weak self] in self?.current.onDismiss() }]
                    + (current.blocked == nil ? [ChatCardParts.button(current.button, prominent: true, identifier: "action-run", action: run)] : [])
            )
        case .accepted:
            ChatCardParts.done(current.doneText, trailing: current.again.flatMap { again in
                current.blocked == nil ? ChatCardParts.button(again, identifier: "action-again", action: run) : nil
            })
        case .dismissed:
            ChatCardParts.note(String(localized: "Dismissed"))
        }
        if current.state == .drafting { ChatCardParts.reserve(footer) }
        if current.running {
            for case let button as UIButton in (footer as? UIStackView)?.arrangedSubviews ?? [] { button.isEnabled = false }
        }
        footerSlot.addArrangedSubview(footer)
    }
}
