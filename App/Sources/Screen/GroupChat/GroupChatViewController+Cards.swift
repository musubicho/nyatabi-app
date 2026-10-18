import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension GroupChatViewController {
    func cardRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> {
        UICollectionView.CellRegistration { [weak self] cell, _, id in
            guard let self, let row = rows[id], let message = timeline?.messages.last(where: { $0.id == id }) else { return }
            let shown = cardPresentation(message)
            var factory = GroupCardFactory(store: AppServices.store, ledger: ledger, model: cards)
            factory.poll = { [weak self] id in self?.timeline?.messages.last { $0.id == id && $0.poll != nil } }
            guard let card = factory.configuration(message, presentation: shown, events: cardEvents(message)) else { return }
            cell.contentConfiguration = GroupAgentCardConfiguration(card: card, showsSender: row.showsSender,
                                                                    invocation: row.invocation.flatMap { $0.endsRun ? $0.footnote : nil },
                                                                    interactive: shown.interactive)
            cell.backgroundConfiguration = .clear()
        }
    }

    func cardPresentation(_ message: GroupMessage) -> GroupCardPresentation {
        let accepted = (try? AppServices.store.hasAcceptedGroupCard(id: message.id)) ?? false
        return GroupCardPresentation(message: message, userId: me?.userId, acceptedLocally: accepted, ledgerReadOnly: isReadOnly, people: people)
    }

    func retryCardResolutions() {
        guard let timeline else { return }
        let store = AppServices.store
        cards.retry(timeline.messages, userId: me?.userId) { (try? store.hasAcceptedGroupCard(id: $0)) ?? false }
    }

    private func cardEvents(_ message: GroupMessage) -> GroupCardEvents {
        GroupCardEvents(
            accept: { [weak self] selected in self?.acceptCard(message.id, selected: selected) },
            dismiss: { [weak self] in self?.dismissCard(message.id) },
            revise: { [weak self] in self?.reviseCard(message.id) },
            openExpense: { [weak self] id in self?.openCardExpense(id) },
            openLedger: { [weak self] date in self?.openCardLedger(on: date) },
            expandMap: { [weak self] route in self?.navigationController?.pushViewController(PlanRouteMapViewController(model: route), animated: true) })
    }

    private func liveCard(_ id: EntityID) -> GroupMessage? {
        timeline?.messages.last { $0.id == id && $0.kind == .agentCard }
    }

    private func acceptCard(_ id: EntityID, selected: [Int]) {
        guard let message = liveCard(id), let card = message.card, let userId = me?.userId else { return }
        let store = AppServices.store
        let ledgerId = ledger.id
        Task { [weak self, cards] in
            do {
                switch card.kind {
                case .proposal:
                    let proposal = try ExpenseProposal.decode(card.payload)
                    let place = (proposal.place ?? proposal.fromPoll.map { _ in PlaceHint(name: "") }).flatMap { ProposalPlaceRow.chosen(hint: $0, candidates: cards.candidates(id), choice: cards.placeOverrides[id]) }
                    try await cards.accept(message, prepare: { try await self?.ensureRate(proposal.currency) ?? false }) {
                        try store.acceptGroupExpense(message, userId: userId, place: place, plan: cards.planOverrides[id])
                    }
                case .repayment:
                    let currency = try RepaymentProposal.decode(card.payload).currency
                    try await cards.accept(message, prepare: { try await self?.ensureRate(currency) ?? false }) {
                        try store.acceptGroupRepayment(message, userId: userId)
                    }
                case .planProposal:
                    let items = try PlanProposal.decode(card.payload).plans
                    var plans: [Plan] = []
                    try await cards.accept(message) { plans = try store.acceptGroupPlans(message, userId: userId, selected: selected) }
                    AcceptedPlaces.fill(plans, items: items, selected: selected, resolved: cards.routes[id]?.places ?? [:], ledgerId: ledgerId, store: store)
                case .planChanges:
                    var relocations: [PlanRelocation] = []
                    try await cards.accept(message) { relocations = try store.acceptGroupPlanChanges(message, userId: userId, selected: selected) }
                    AcceptedPlaces.relocate(relocations, ledgerId: ledgerId, store: store)
                case .booking:
                    try await self?.acceptBooking(message, userId: userId)
                }
            } catch {
                guard !GroupCardModel.isSettled(error, acceptedLocally: (try? store.hasAcceptedGroupCard(id: id)) ?? false) else { return }
                self?.showCardFailure(card.kind, NetworkFailure.message(error))
            }
        }
    }

    private func acceptBooking(_ message: GroupMessage, userId: String) async throws {
        let store = AppServices.store
        let proposal = try BookingProposal.decode(message.card?.payload ?? "")
        var plan: Plan?
        do {
            try await cards.accept(message, prepare: { [weak self] in
                guard let currency = proposal.payment?.currency else { return true }
                return try await self?.ensureRate(currency) ?? false
            }, dismissWhen: { if case PlanError.notFound = $0 { true } else { false } }) {
                plan = try store.acceptGroupBooking(message, userId: userId).plan
            }
            cards.errors[message.id] = nil
        } catch PlanError.notFound {
            cards.errors[message.id] = nil
            showCardFailure(.booking, String(localized: "The plans have changed. Please send it again."))
        } catch let error where GroupCardModel.isSettled(error, acceptedLocally: (try? store.hasAcceptedGroupCard(id: message.id)) ?? false) {
            cards.errors[message.id] = nil
        } catch {
            cards.errors[message.id] = NetworkFailure.message(error)
        }
        render(reconfiguring: [.message(message.id)])
        if let plan { AcceptedPlaces.fill(booking: plan, hint: proposal.booking.place, ledgerId: ledger.id, store: store) }
    }

    private func ensureRate(_ currency: String) async throws -> Bool {
        try await ExpenseRateCompletion.ensure(currency: currency, ledgerId: ledger.id, from: self)
    }

    private func dismissCard(_ id: EntityID) {
        guard let message = liveCard(id) else { return }
        Task { [cards] in
            do { try await cards.dismiss(message) } catch {
                Toast.show(String(localized: "Couldn't dismiss the card"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
    }

    private func reviseCard(_ id: EntityID) {
        guard let message = liveCard(id) else { return }
        Task { [weak self, cards] in
            do {
                try await cards.revise(message) {
                    guard let self else { return }
                    self.startReply(to: id)
                    self.chosenMentions[GroupPeople.agentName] = GroupMessage.agentParticipantId
                    self.composer.text = "@\(GroupPeople.agentName) "
                }
            } catch {
                Toast.show(String(localized: "Couldn't dismiss the card"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
    }

    private func openCardExpense(_ id: EntityID) {
        let me = people.me.flatMap { EntityID($0) }
        navigationController?.pushViewController(ExpenseDetailViewController(expenseId: id, myParticipantId: me), animated: true)
    }

    private func openCardLedger(on date: String?) {
        let controller = LedgerViewController(ledger: ledger)
        controller.journeyTarget = date
        navigationController?.pushViewController(controller, animated: true)
    }

    private func showCardFailure(_ kind: GroupAgentCard.Kind, _ message: String) {
        let title = switch kind {
        case .proposal, .repayment, .booking: String(localized: "Couldn't record the expense")
        case .planProposal: String(localized: "Couldn't add the plans")
        case .planChanges: String(localized: "Couldn't change the plans")
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
