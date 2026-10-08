import LedgerDomain
import UIKit

extension LedgerViewController {
    var tripView: TripView? {
        guard !pastOnly, ledger.isTrip, let stage = TripStage(ledger: ledger, now: Date()) else { return nil }
        let hasPlans = plans.values.contains { $0.startDate != nil && $0.canceledAt == nil && $0.deletedAt == nil }
        return TripView.resolve(ledgerId: ledger.id, stage: stage, hasPlans: hasPlans)
    }

    var canSwitchTripView: Bool {
        tripView != nil && TripStage(ledger: ledger, now: Date()).map(TripView.isSwitchable) == true
    }

    func tripViewMenu() -> UIMenu {
        let current = tripView
        return UIMenu(children: TripView.allCases.map { view in
            UIAction(title: view.title, subtitle: view.subtitle, image: MusubiIcon.uiImage(for: view.symbol), state: view == current ? .on : .off) { [weak self] _ in
                guard let self else { return }
                TripView.remember(view, ledgerId: ledger.id)
                applyFilter()
                reloadBalance()
            }
        })
    }
}
