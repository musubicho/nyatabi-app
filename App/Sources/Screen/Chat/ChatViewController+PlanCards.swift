import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func planProposalConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let plans = ledger.flatMap { ledger in try? session.store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) } } ?? []
            let route = ledger.flatMap { planRouteModel(message, ledger: $0) }
            cell.contentConfiguration = PlanProposalCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, state: message.proposalState ?? .dismissed,
                proposal: Result { try PlanProposal.decode(message.payload ?? "") },
                addedTitles: Set(plans.map { PlanProposalCardConfiguration.key($0.title) }),
                route: route,
                onAccept: { [weak self] selected in self?.acceptPlans(message, selected: selected) },
                onDismiss: { [weak self] in self?.session.dismiss(message) },
                onOpen: { [weak self] in ledger.map { self?.openLedger($0) } },
                onExpandMap: { [weak self] in route.map { self?.openRouteMap($0, from: message.id) } })
        }
    }

    func planChangesConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let plans = ledger.flatMap { ledger in try? session.store.writer.read { try Plan.filter(Column("ledgerId") == ledger.id.description).fetchAll($0) } } ?? []
            cell.contentConfiguration = PlanChangesCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, state: message.proposalState ?? .dismissed,
                proposal: Result { try PlanChangeProposal.decode(message.payload ?? "") },
                plans: plans,
                onAccept: { [weak self] selected in self?.acceptPlanChanges(message, selected: selected) },
                onDismiss: { [weak self] in self?.session.dismiss(message) },
                onOpen: { [weak self] in ledger.map { self?.openLedger($0) } })
        }
    }

    func planRouteModel(_ message: Message, ledger: Ledger) -> PlanRouteModel? {
        let drafting = message.proposalState == .drafting
        if let model = planRoutes[message.id], !drafting { return model }
        guard let plans = try? PlanProposal.decode(message.payload ?? "").plans else { return planRoutes[message.id] }
        // The last plan of a streaming card may still be writing its place.
        let items = drafting ? Array(plans.dropLast()) : plans
        if let model = planRoutes[message.id] {
            model.update(items: items)
            return model
        }
        let model = PlanRouteModel(messageId: message.id, items: items, ledger: ledger, store: session.store, saves: !drafting)
        planRoutes[message.id] = model
        return model
    }

    func adoptDraftRoute(_ draftId: EntityID, by message: Message) {
        guard let model = planRoutes.removeValue(forKey: draftId), message.kind == .planProposal,
              let items = try? PlanProposal.decode(message.payload ?? "").plans else { return }
        model.adopt(messageId: message.id, items: items)
        planRoutes[message.id] = model
    }

    func openRouteMap(_ model: PlanRouteModel, from messageId: EntityID) {
        let controller = PlanRouteMapViewController(model: model)
        controller.preferredTransition = .zoom { [weak self] _ in self?.planCard(messageId)?.mapView }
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
