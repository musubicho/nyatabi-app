import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

struct GroupCardEvents {
    var accept: @MainActor ([Int]) -> Void = { _ in }
    var dismiss: @MainActor () -> Void = {}
    var revise: @MainActor () -> Void = {}
    var openExpense: @MainActor (EntityID) -> Void = { _ in }
    var openLedger: @MainActor (String?) -> Void = { _ in }
    var expandMap: @MainActor (PlanRouteModel) -> Void = { _ in }
}

@MainActor struct GroupCardFactory {
    let store: LedgerStore
    let ledger: Ledger
    let model: GroupCardModel
    var poll: (EntityID) -> GroupMessage? = { _ in nil }

    func configuration(_ message: GroupMessage, presentation: GroupCardPresentation, events: GroupCardEvents) -> UIContentConfiguration? {
        guard let card = message.card else { return nil }
        return switch card.kind {
        case .proposal: proposal(message, card: card, presentation, events)
        case .repayment: repayment(message, card: card, presentation, events)
        case .planProposal: plans(message, card: card, presentation, events)
        case .planChanges: planChanges(message, card: card, presentation, events)
        case .booking: booking(message, card: card, presentation, events)
        }
    }

    static func expenseId(_ message: GroupMessage) -> EntityID {
        EntityID.derived(from: message.id, slot: message.card?.kind == .booking ? 1 : 0)
    }

    private func proposal(_ message: GroupMessage, card: GroupAgentCard, _ shown: GroupCardPresentation, _ events: GroupCardEvents) -> ProposalCardConfiguration {
        let expenseId = Self.expenseId(message)
        let expense = shown.state == .accepted ? recorded(expenseId) : nil
        let preview = preview(card.payload, message: message, expense: expense)
        let occurredAt = (try? preview.get())?.occurredAt ?? message.createdAt
        let proposal = try? ExpenseProposal.decode(card.payload)
        return ProposalCardConfiguration(
            id: message.id, readOnly: shown.readOnly, footnote: shown.footnote, state: shown.state, preview: preview,
            placeRow: placeRow(message, proposal: proposal, expense: expense, shown: shown, occurredAt: occurredAt),
            placeTitle: pollSource(proposal).map { String(localized: "From the \($0.createdAt.formatted(date: .omitted, time: .shortened)) poll") },
            planRow: planRow(message, proposal: proposal, expense: expense, shown: shown, occurredAt: occurredAt),
            accepting: model.accepting.contains(message.id),
            onAccept: { events.accept([]) },
            onDismiss: events.dismiss,
            onOpen: { events.openExpense(expenseId) },
            onSelectPlace: { [model] in model.selectPlace($0, for: message.id) },
            onSelectPlan: { [model] in model.selectPlan($0, for: message.id) },
            onRetarget: { _ in })
    }

    private func repayment(_ message: GroupMessage, card: GroupAgentCard, _ shown: GroupCardPresentation, _ events: GroupCardEvents) -> RepaymentCardConfiguration {
        let participants = (try? store.participants(ledgerId: ledger.id)) ?? []
        let resolved = Result { try RepaymentProposal.decode(card.payload).resolve(participants: participants.map { ($0.id, $0.name) }) }
        return RepaymentCardConfiguration(
            id: message.id, readOnly: shown.readOnly, footnote: shown.footnote, state: shown.state, repayment: resolved,
            names: Dictionary(participants.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 }), accepting: model.accepting.contains(message.id),
            onAccept: { events.accept([]) }, onDismiss: events.dismiss)
    }

    private func plans(_ message: GroupMessage, card: GroupAgentCard, _ shown: GroupCardPresentation, _ events: GroupCardEvents) -> PlanProposalCardConfiguration {
        let proposal = Result { try PlanProposal.decode(card.payload) }
        let plans = (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? []
        let route = (try? proposal.get()).map { model.route(message, items: $0.plans, ledger: ledger, store: store) }
        return PlanProposalCardConfiguration(
            id: message.id, readOnly: shown.readOnly, footnote: shown.footnote, accepting: model.accepting.contains(message.id), state: shown.state,
            proposal: proposal, addedTitles: Set(plans.map { PlanProposalCardConfiguration.key($0.title) }), route: route,
            onAccept: events.accept, onDismiss: events.dismiss, onOpen: { events.openLedger(nil) },
            onExpandMap: { route.map(events.expandMap) })
    }

    private func planChanges(_ message: GroupMessage, card: GroupAgentCard, _ shown: GroupCardPresentation, _ events: GroupCardEvents) -> PlanChangesCardConfiguration {
        let plans = (try? store.writer.read { try Plan.filter(Column("ledgerId") == ledger.id.description).fetchAll($0) }) ?? []
        return PlanChangesCardConfiguration(
            id: message.id, readOnly: shown.readOnly, footnote: shown.footnote, accepting: model.accepting.contains(message.id), state: shown.state,
            proposal: Result { try PlanChangeProposal.decode(card.payload) }, plans: plans,
            onAccept: events.accept, onDismiss: events.dismiss, onOpen: { events.openLedger(nil) })
    }

    private func booking(_ message: GroupMessage, card: GroupAgentCard, _ shown: GroupCardPresentation, _ events: GroupCardEvents) -> BookingCardConfiguration {
        let proposal = Result { try BookingProposal.decode(card.payload) }
        let expense = shown.state == .accepted ? recorded(Self.expenseId(message)) : nil
        let payment = (try? proposal.get().payment).map { payment in
            Result {
                let json = String(decoding: try JSONEncoder().encode(payment), as: UTF8.self)
                return try preview(json, message: message, expense: expense).get()
            }
        }
        return BookingCardConfiguration(
            id: message.id, readOnly: shown.readOnly, footnote: shown.footnote, accepting: model.accepting.contains(message.id), state: shown.state,
            proposal: proposal, payment: payment,
            myName: store.myName(in: ledger.id), error: shown.state == .pending ? model.errors[message.id] : nil,
            onAccept: { events.accept([]) }, onRevise: events.revise,
            onOpen: { events.openLedger(try? proposal.get().booking.startDate) })
    }

    private func preview(_ payload: String, message: GroupMessage, expense: Expense?) -> Result<ProposalPreview, Error> {
        if let expense, case .success(let saved) = ProposalPreview.make(payload: payload, createdAt: message.createdAt, ledger: ledger, store: store, expenseId: expense.id) {
            return .success(saved)
        }
        return ProposalPreview.make(payload: payload, createdAt: message.createdAt, ledger: ledger, store: store)
    }

    private func recorded(_ id: EntityID) -> Expense? {
        try? store.writer.read { try Expense.fetchOne($0, key: id.description) }.flatMap { $0.deletedAt == nil ? $0 : nil }
    }

    private func placeRow(_ message: GroupMessage, proposal: ExpenseProposal?, expense: Expense?, shown: GroupCardPresentation, occurredAt: Date) -> ProposalPlaceRow? {
        if shown.state == .accepted {
            guard let placeId = expense?.placeId, let place = try? store.writer.read({ try Place.fetchOne($0, key: placeId.description) }) else { return nil }
            return .fixed(name: [place.name, place.branch].compactMap { $0 }.joined(separator: " "), subtitle: place.address)
        }
        guard shown.state == .pending, !shown.readOnly else { return nil }
        if let hint = proposal?.place {
            model.searchPlaces(message, hint: hint, occurredAt: occurredAt)
            return ProposalPlaceRow(hint: hint, candidates: model.candidates(message.id), choice: model.placeOverrides[message.id])
        }
        guard let option = pollSource(proposal)?.option else { return nil }
        if let point = option.point {
            let name = point.name ?? option.text ?? ""
            model.pinPlace(message, Candidate(name: name, address: point.address, latitude: point.lat, longitude: point.lng,
                                              providerId: point.providerId, provider: point.provider))
            return ProposalPlaceRow(hint: PlaceHint(name: name), candidates: model.candidates(message.id), choice: model.placeOverrides[message.id])
        }
        guard let placeId = option.place?.placeId else { return nil }
        GroupPlaceDetails.shared.load([placeId])
        switch GroupPlaceDetails.shared.states[placeId] {
        case .loaded(let details)?:
            model.searchPlace(message, named: details.name, near: CLLocationCoordinate2D(latitude: details.latitude, longitude: details.longitude))
            return ProposalPlaceRow(hint: PlaceHint(name: details.name), candidates: model.candidates(message.id), choice: model.placeOverrides[message.id])
        case .failed?:
            return .unresolved
        case .loading?, nil:
            return .searching
        }
    }

    private func pollSource(_ proposal: ExpenseProposal?) -> (createdAt: Date, option: GroupPoll.Option?)? {
        guard let from = proposal?.fromPoll, let id = EntityID(from.messageId), let message = poll(id), let options = message.poll?.options else { return nil }
        return (message.createdAt, options.first { $0.id == from.optionId })
    }

    private func planRow(_ message: GroupMessage, proposal: ExpenseProposal?, expense: Expense?, shown: GroupCardPresentation, occurredAt: Date) -> ProposalPlanRow? {
        guard ledger.isTrip else { return nil }
        let plans = (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? []
        switch shown.state {
        case .accepted:
            return plans.first { $0.id == expense?.planId }.map { .fixed($0) }
        case .pending, .drafting:
            let row = ProposalPlanRow.pending(proposal, plans: plans, ledger: ledger, occurredAt: occurredAt, choice: model.planOverrides[message.id])
            guard shown.readOnly else { return row }
            guard case .pending(_, let selected?) = row else { return nil }
            return .fixed(selected)
        case .dismissed:
            return nil
        }
    }
}
