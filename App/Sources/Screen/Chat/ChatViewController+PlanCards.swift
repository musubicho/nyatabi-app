import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func planProposalRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let plans = ledger.flatMap { ledger in try? session.store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) } } ?? []
            let route = ledger.flatMap { planRouteModel(message, ledger: $0) }
            cell.contentConfiguration = UIHostingConfiguration {
                PlanProposalCardView(state: message.proposalState ?? .dismissed,
                                     proposal: Result { try PlanProposal.decode(message.payload ?? "") },
                                     addedTitles: Set(plans.map { PlanProposalCardView.key($0.title) }),
                                     onAccept: { [weak self] selected in self?.acceptPlans(message, selected: selected) },
                                     onDismiss: { [weak self] in self?.session.dismiss(message) },
                                     onOpen: { [weak self] in ledger.map { self?.openLedger($0) } },
                                     route: route,
                                     onExpandMap: { [weak self] in route.map { self?.openRouteMap($0) } })
                    .id(message.id)
            }.margins(.vertical, 2)
        }
    }

    func planChangesRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let plans = ledger.flatMap { ledger in try? session.store.writer.read { try Plan.filter(Column("ledgerId") == ledger.id.description).fetchAll($0) } } ?? []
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

    func planRouteModel(_ message: Message, ledger: Ledger) -> PlanRouteModel? {
        if let model = planRoutes[message.id] { return model }
        guard let items = try? PlanProposal.decode(message.payload ?? "").plans else { return nil }
        let model = PlanRouteModel(messageId: message.id, items: items, ledger: ledger, store: session.store)
        planRoutes[message.id] = model
        return model
    }

    func openRouteMap(_ model: PlanRouteModel) {
        let controller = UIHostingController(rootView: PlanRouteMapView(model: model, interactive: true).ignoresSafeArea(edges: .bottom))
        controller.title = String(localized: "Route")
        controller.navigationItem.largeTitleDisplayMode = .never
        navigationController?.pushViewController(controller, animated: true)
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
