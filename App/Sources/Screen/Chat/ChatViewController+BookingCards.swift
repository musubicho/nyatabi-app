import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func bookingRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let store = AppServices.store
            let ledger = session.targetLedger(for: message)
            let proposal = Result { try BookingProposal.decode(message.payload ?? "") }
            let payment = (try? proposal.get().payment).flatMap { payment in
                ledger.flatMap { ledger in
                    (try? JSONEncoder().encode(payment)).flatMap {
                        try? ProposalPreview.make(payload: String(decoding: $0, as: UTF8.self), createdAt: message.createdAt, ledger: ledger, store: store).get()
                    }
                }
            }
            let myName = ledger.flatMap { ledger in
                try? store.writer.read { db in
                    try String.fetchOne(db, sql: """
                        SELECT p.name FROM member m JOIN participant p ON p.id = m.participantId WHERE m.ledgerId = ? AND m.actorId = ?
                        """, arguments: [ledger.id.description, store.actorId.description])
                }
            }
            cell.contentConfiguration = UIHostingConfiguration {
                BookingCardView(state: message.proposalState ?? .dismissed, proposal: proposal, payment: payment, myName: myName,
                                onAccept: { [weak self] in self?.acceptBooking(message) },
                                onRevise: { [weak self] in self?.revise() },
                                onOpen: { [weak self] in
                                    guard let ledger else { return }
                                    self?.openLedger(ledger, on: try? proposal.get().booking.startDate)
                                })
                    .id(message.id)
            }
        }
    }

    func acceptBooking(_ message: Message) {
        Task {
            await session.syncCards()
            do { try session.acceptBooking(message) }
            catch PlanError.notFound { showFailure("没能确认预订", BookingChanged()) }
            catch { showFailure("没能确认预订", error) }
        }
    }

    func openLedger(_ ledger: Ledger, on date: String?) {
        let controller = LedgerViewController(ledger: ledger)
        controller.journeyTarget = date
        navigationController?.pushViewController(controller, animated: true)
    }
}

private struct BookingChanged: LocalizedError {
    var errorDescription: String? { "行程已变化，请重新发一次" }
}
