import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func alternativeItems(for planId: EntityID) -> [Item] {
        guard let list = alternatives[planId], !list.isEmpty else { return [] }
        return [.alternatives(planId)] + (expandedAlternatives.contains(planId) ? list.map { .alternative($0.id) } : [])
    }

    func configureAlternativeCell(_ cell: UICollectionViewListCell, _ item: Item) {
        switch item {
        case .alternatives(let planId):
            let list = alternatives[planId] ?? []
            let expanded = expandedAlternatives.contains(planId)
            cell.contentConfiguration = UIHostingConfiguration { AlternativeSummaryRowView(alternatives: list, expanded: expanded) }
                .margins(.top, 0).margins(.bottom, 10).margins(.leading, Spacing.m)
        case .alternative(let id):
            guard let alternative = alternative(id) else { cell.contentConfiguration = nil; return }
            let readOnly = isReadOnly
            cell.contentConfiguration = UIHostingConfiguration { [places] in
                AlternativeRowView(alternative: alternative, places: places, readOnly: readOnly) { [weak self] in self?.swapAlternative(alternative) }
            }
            .margins(.vertical, 8).margins(.leading, Spacing.m)
        default:
            cell.contentConfiguration = nil
        }
    }

    func toggleAlternatives(_ planId: EntityID) {
        if expandedAlternatives.contains(planId) { expandedAlternatives.remove(planId) } else { expandedAlternatives.insert(planId) }
        applyFilter()
    }

    func openAlternative(_ id: EntityID) {
        guard let alternative = alternative(id), let plan = plans[alternative.planId] else { return }
        PlanForm.presentAlternative(from: self, ledger: ledger, plan: plan, alternative: alternative)
    }

    func addAlternative(to planId: EntityID) {
        guard !isReadOnly, let plan = plans[planId] else { return }
        expandedAlternatives.insert(planId)
        PlanForm.presentAlternative(from: self, ledger: ledger, plan: plan, alternative: nil)
    }

    func alternativeMenu(id: EntityID) -> UIMenu {
        guard let alternative = alternative(id) else { return UIMenu() }
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                UIAction(title: alternative.swappedAt == nil ? String(localized: "Switch to This Backup") : String(localized: "Switch Back"), musubi: "arrow.2.squarepath") { [weak self] _ in
                    self?.swapAlternative(alternative)
                },
                UIAction(title: String(localized: "Edit Backup"), musubi: "calendar.badge.clock") { [weak self] _ in self?.openAlternative(id) },
            ]),
            UIAction(title: String(localized: "Delete"), musubi: "trash", attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                PlanForm.confirmDeleteAlternative(alternative, on: self)
            },
        ])
    }

    private func swapAlternative(_ alternative: PlanAlternative) {
        do {
            try AppServices.store.swapPlanAlternative(id: alternative.id, reason: nil)
            Toast.show(String(localized: "Switched to “\(alternative.title)”")) { try AppServices.store.swapPlanAlternative(id: alternative.id, reason: alternative.swapReason) }
        } catch {
            PlanForm.fail(error, on: self)
        }
    }

    private func alternative(_ id: EntityID) -> PlanAlternative? {
        alternatives.values.lazy.flatMap { $0 }.first { $0.id == id }
    }
}
