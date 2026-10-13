import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension ChatViewController {
    func nearbyConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let drafting = message.proposalState == .drafting
            if !drafting, let card = NearbyCard.decode(message.payload), card.status == .ok, !card.isGoogle, !card.isEmpty {
                let places = card.mapPlaces
                cell.contentConfiguration = UIHostingConfiguration {
                    HStack(spacing: 0) {
                        ChatPlacesView(places: places.map(\.candidate), numbers: places.map(\.ref), distances: places.map(\.distanceM),
                                       footnote: String(localized: "Apple Maps · No ratings or opening hours")) { [weak self] in self?.openPlaces($0) }
                        Spacer(minLength: 0)
                    }
                }.margins(.vertical, 2)
                return
            }
            cell.contentConfiguration = NearbyCardConfiguration(
                id: message.id, payload: message.payload, drafting: drafting, isPro: BillingModel.shared.hasCloudPro,
                onOpen: { UIApplication.shared.open($0) },
                onSend: { [weak self] text in self?.withAIConsent { [weak self] in _ = self?.send(text) } },
                onUpgrade: { [weak self] in self?.present(UIHostingController(rootView: PaywallSheet(context: .placeSearch)), animated: true) })
        }
    }
}
