import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func bookingRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let store = session.store
            let ledger = session.targetLedger(for: message)
            let proposal = Result { try BookingProposal.decode(message.payload ?? "") }
            let payment = (try? proposal.get().payment).map { payment in
                Result {
                    guard let ledger else { throw ProposalError.ledgerUnavailable }
                    let json = String(decoding: try JSONEncoder().encode(payment), as: UTF8.self)
                    return try ProposalPreview.make(payload: json, createdAt: message.createdAt, ledger: ledger, store: store, expenseId: message.expenseId).get()
                }
            }
            let myName = ledger.flatMap { store.myName(in: $0.id) }
            cell.contentConfiguration = UIHostingConfiguration {
                BookingCardView(state: message.proposalState ?? .dismissed, proposal: proposal, payment: payment, myName: myName,
                                error: cardErrors[message.id],
                                onAccept: { [weak self] in self?.acceptBooking(message) },
                                onRevise: { [weak self] in self?.revise() },
                                onOpen: { [weak self] in
                                    guard let ledger else { return }
                                    self?.openLedger(ledger, on: try? proposal.get().booking.startDate)
                                })
                    .id(message.id)
            }.margins(.vertical, 2)
        }
    }

    func acceptBooking(_ message: Message) {
        Task {
            do {
                if let ledger = session.targetLedger(for: message), let payment = try BookingProposal.decode(message.payload ?? "").payment {
                    guard try await ExpenseRateCompletion.ensure(currency: payment.currency, ledgerId: ledger.id, from: self, store: session.store) else { return }
                }
                await session.syncCards()
                try session.acceptBooking(message)
                cardErrors[message.id] = nil
            } catch PlanError.notFound {
                cardErrors[message.id] = String(localized: "The plans have changed. Please send it again.")
            } catch {
                cardErrors[message.id] = error.localizedDescription
            }
            refreshPlaceRow(for: message.id)
        }
    }

    func openLedger(_ ledger: Ledger, on date: String?) {
        let controller = LedgerViewController(ledger: ledger)
        controller.journeyTarget = date
        navigationController?.pushViewController(controller, animated: true)
    }
}

extension LedgerStore {
    func myName(in ledgerId: EntityID) -> String? {
        try? writer.read { db in
            try String.fetchOne(db, sql: "SELECT p.name FROM member m JOIN participant p ON p.id = m.participantId WHERE m.ledgerId = ? AND m.actorId = ?",
                                arguments: [ledgerId.description, actorId.description])
        }
    }
}
