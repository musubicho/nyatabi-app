import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor private var settlingWeather: Set<EntityID> = []

extension ChatViewController {
    func weatherConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let ledger = session.targetLedger(for: message)
            let notice = message.payload.flatMap { try? WeatherNotice.decode($0) }
            let kinds = WeatherCardText.kinds(notice, store: session.store)
            cell.contentConfiguration = WeatherCardConfiguration(
                notice: notice, state: message.proposalState ?? .dismissed, readOnly: isReadOnlyLedger,
                busy: settlingWeather.contains(message.id), timeZone: (notice?.timeZone ?? ledger?.timeZone).flatMap(TimeZone.init(identifier:)) ?? .current,
                planKind: kinds.plan, backupKind: kinds.backup,
                onSwitch: { [weak self] in self?.settleWeather(message, applied: true) },
                onDismiss: { [weak self] in self?.settleWeather(message, applied: false) })
        }
    }

    private func settleWeather(_ message: Message, applied: Bool) {
        guard let notice = message.payload.flatMap({ try? WeatherNotice.decode($0) }), settlingWeather.insert(message.id).inserted else { return }
        refreshPlaceRow(for: message.id)
        let store = session.store
        Task {
            defer {
                settlingWeather.remove(message.id)
                refreshPlaceRow(for: message.id)
            }
            do {
                let result = try await AppServices.relay.resolveNotice(id: notice.id, resolution: applied ? "applied" : "dismissed")
                guard result.won, applied, notice.alternativeId != nil else {
                    try store.settleWeatherNotice(messageId: message.id, resolution: result.resolution)
                    if result.won, applied { send(WeatherCardText.findPrompt(notice)) }
                    return
                }
                do {
                    try store.acceptWeatherNotice(messageId: message.id)
                } catch PlanError.notFound {
                    try? store.settleWeatherNotice(messageId: message.id, resolution: "dismissed")
                    showFailure(String(localized: "Couldn't switch the plan"), PlanError.notFound(.alternative))
                }
            } catch {
                showFailure(String(localized: "Couldn't switch the plan"), error)
            }
        }
    }
}
