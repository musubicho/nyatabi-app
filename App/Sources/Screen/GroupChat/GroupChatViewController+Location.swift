import LedgerDomain
import LedgerPersistence
import UIKit

extension GroupChatViewController {
    func openLocation(_ id: EntityID) {
        switch rows[id]?.location {
        case let .point(point)?:
            navigationController?.pushViewController(GroupPlaceMapViewController(point: point, ledgerId: ledger.id), animated: true)
        case .live?:
            openLiveMap()
        case nil:
            break
        }
    }

    func openLiveMap() {
        let ledger = ledger
        let map = JourneyMapController.make(model: JourneyMapModel(ledger: ledger), companions: true) { [weak self] date, _ in
            let journey = LedgerViewController(ledger: ledger)
            journey.journeyTarget = date
            self?.navigationController?.pushViewController(journey, animated: true)
        }
        navigationController?.pushViewController(map, animated: true)
    }

    func stopLiveSharing() {
        let ledgerId = ledger.id
        Task {
            do {
                try await CompanionLocations.shared.stopLive(ledgerId: ledgerId)
            } catch {
                Toast.show(String(localized: "Couldn't stop sharing"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
    }
}
