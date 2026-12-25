import AgentClient
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension ChatViewController {
    func accept(_ message: Message) {
        guard acceptingProposal == nil, let ledger = session.targetLedger(for: message) else { return }
        let candidate = decodedProposal(message)?.place.flatMap { hint in
            ProposalPlaceRow.chosen(hint: hint, candidates: placeCandidates(message), choice: placeOverrides[message.id], attached: attachedPlaces[message.id])
        }
        acceptingProposal = message.id
        refreshPlaceRow(for: message.id)
        Task {
            defer {
                acceptingProposal = nil
                refreshPlaceRow(for: message.id)
            }
            do {
                let currency = try message.kind == .repayment
                    ? RepaymentProposal.decode(message.payload ?? "").currency
                    : ExpenseProposal.decode(message.payload ?? "").currency
                guard try await ExpenseRateCompletion.ensure(currency: currency, ledgerId: ledger.id, from: self, store: session.store) else { return }
                await session.syncCards()
                try session.accept(message, place: candidate, plan: planOverrides[message.id])
            } catch {
                showFailure(String(localized: "Couldn't record the expense"), error)
            }
        }
    }

    func decodedProposal(_ message: Message) -> ExpenseProposal? {
        guard message.kind == .proposal, let payload = message.payload else { return nil }
        return try? ExpenseProposal.decode(payload)
    }

    func placeRow(for message: Message, occurredAt: Date) -> ProposalPlaceRow? {
        if message.proposalState == .accepted {
            guard let expenseId = message.expenseId, let place = acceptedPlace(expenseId: expenseId) else { return nil }
            let name = [place.name, place.branch].compactMap { $0 }.joined(separator: " ")
            return .fixed(name: name, subtitle: place.address)
        }
        guard let hint = decodedProposal(message)?.place else { return nil }
        if message.proposalState == .drafting { return ProposalPlaceRow(hint: hint, candidates: nil, choice: nil) }
        startPlaceSearchIfNeeded(message: message, hint: hint, occurredAt: occurredAt)
        return ProposalPlaceRow(hint: hint, candidates: placeCandidates(message), choice: placeOverrides[message.id], attached: attachedPlaces[message.id])
    }

    func placeCandidates(_ message: Message) -> [Candidate]? {
        guard case .candidates(let list) = placeLookups[message.id] else { return nil }
        return list
    }

    func selectPlace(_ candidate: Candidate?, for message: Message) {
        placeOverrides[message.id] = candidate.map(ProposalPlaceChoice.candidate) ?? .declined
        refreshPlaceRow(for: message.id)
    }

    func startPlaceSearchIfNeeded(message: Message, hint: PlaceHint, occurredAt: Date) {
        guard placeLookups[message.id] == nil else { return }
        placeLookups[message.id] = .searching
        guard let ledgerId = session.targetLedger(for: message)?.id else {
            placeLookups[message.id] = .candidates([])
            return
        }
        let resolved = message.resolvedPlace("place")
        // An Apple place the agent attached shows at once; the name search only fills the other choices.
        if let apple = resolved?.candidate {
            attachedPlaces[message.id] = apple
            placeLookups[message.id] = .candidates([apple])
        }
        Task { [weak self] in
            let attached = await PlaceSearch.attached(resolved, name: hint.name)
            let results = await PlaceSearch.search(hint: hint, ledgerId: ledgerId, occurredAt: occurredAt, runId: message.agentRunId)
            guard let self else { return }
            attachedPlaces[message.id] = attached
            placeLookups[message.id] = .candidates(attached.map { PlaceMatching.leading($0, in: results) } ?? results)
            refreshPlaceRow(for: message.id)
        }
    }

    func reconfigureAll() {
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    static func showContinueFailure(_ message: String) {
        Toast.show(String(localized: "Couldn’t continue this reply"), detail: message, style: .failure)
    }

    func reconfigure(kind: MessageKind) {
        var snapshot = dataSource.snapshot()
        let items = snapshot.itemIdentifiers.filter { messages[$0.id]?.kind == kind }
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func refreshPlaceRow(for messageId: EntityID) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Item(id: messageId)) != nil else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems([Item(id: messageId)])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func acceptedPlace(expenseId: EntityID) -> Place? {
        try? session.store.writer.read { db in
            guard let expense = try Expense.fetchOne(db, key: expenseId.description), let placeId = expense.placeId else { return nil }
            return try Place.fetchOne(db, key: placeId.description)
        }
    }

    func openExpense(_ expenseId: EntityID?, ledgerId: EntityID?) {
        guard let expenseId, let ledgerId else { return }
        let store = session.store
        let me = try? store.writer.read { db in
            try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == store.actorId.description).fetchOne(db)?.participantId
        }
        navigationController?.pushViewController(ExpenseDetailViewController(expenseId: expenseId, myParticipantId: me), animated: true)
    }
}
