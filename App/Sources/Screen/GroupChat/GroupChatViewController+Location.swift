import LedgerDomain
import LedgerPersistence
import UIKit

extension GroupChatViewController {
    func openLocation(_ id: EntityID) {
        switch rows[id]?.location {
        case let .point(point)?:
            navigationController?.pushViewController(GroupPlaceMapViewController(point: point, ledgerId: ledger.id), animated: true)
        case .live?:
            openLiveMap(focus: Set([rows[id]?.senderDeviceId].compactMap { $0 }))
        case nil:
            break
        }
    }

    func openLiveMap(focus: Set<EntityID>) {
        let ledger = ledger
        let map = JourneyMapController.make(model: JourneyMapModel(ledger: ledger), companions: true, focus: focus) { [weak self] date, _ in
            let journey = LedgerViewController(ledger: ledger)
            journey.journeyTarget = date
            self?.navigationController?.pushViewController(journey, animated: true)
        }
        navigationController?.pushViewController(map, animated: true)
    }

    func stopLiveSharing(then done: @escaping @MainActor () -> Void = {}) {
        let ledgerId = ledger.id
        Task {
            defer { done() }
            do {
                try await CompanionLocations.shared.stopLive(ledgerId: ledgerId)
            } catch {
                Toast.show(String(localized: "Couldn't stop sharing"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
    }
}
