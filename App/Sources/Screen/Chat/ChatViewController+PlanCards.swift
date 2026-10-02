import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func planProposalRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let plans = ledger.flatMap { ledger in try? AppServices.store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) } } ?? []
            cell.contentConfiguration = UIHostingConfiguration {
                PlanProposalCardView(state: message.proposalState ?? .dismissed,
                                     proposal: Result { try PlanProposal.decode(message.payload ?? "") },
                                     addedTitles: Set(plans.map { PlanProposalCardView.key($0.title) }),
                                     onAccept: { [weak self] selected in self?.acceptPlans(message, selected: selected) },
                                     onDismiss: { [weak self] in self?.session.dismiss(message) },
                                     onOpen: { [weak self] in ledger.map { self?.openLedger($0) } })
                    .id(message.id)
            }.margins(.vertical, 2)
        }
    }

    func planChangesRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let plans = ledger.flatMap { ledger in try? AppServices.store.writer.read { try Plan.filter(Column("ledgerId") == ledger.id.description).fetchAll($0) } } ?? []
            cell.contentConfiguration = UIHostingConfiguration {
                PlanChangesCardView(state: message.proposalState ?? .dismissed,
                                    proposal: Result { try PlanChangeProposal.decode(message.payload ?? "") },
                                    plans: plans,
                                    onAccept: { [weak self] selected in self?.acceptPlanChanges(message, selected: selected) },
                                    onDismiss: { [weak self] in self?.session.dismiss(message) },
                                    onOpen: { [weak self] in ledger.map { self?.openLedger($0) } })
                    .id(message.id)
            }.margins(.vertical, 2)
        }
    }

    func acceptPlanChanges(_ message: Message, selected: [Int]) {
        Task {
            await session.syncCards()
            do { try session.acceptPlanChanges(message, selected: selected) } catch { showFailure(String(localized: "Couldn't change the plans"), error) }
        }
    }

    func acceptPlans(_ message: Message, selected: [Int]) {
        Task {
            await session.syncCards()
            do { try session.acceptPlans(message, selected: selected) } catch { showFailure(String(localized: "Couldn't add the plans"), error) }
        }
    }
}
