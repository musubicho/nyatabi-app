import AppDiagnostics
import GRDB
import LedgerDomain
import LedgerSync
import Observation
import UIKit

@MainActor enum WeatherNotices {
    private static var pulling: Task<Void, Never>?

    @discardableResult
    static func pull() -> Task<Void, Never>? {
        guard AccountModel.shared.isSignedIn, !DeveloperMode.isSandbox, !AppServices.relay.compatibility.requiresUpgrade, !AppServices.isRestoring else { return nil }
        if let pulling { return pulling }
        let task = Task { @MainActor in
            defer { pulling = nil }
            do {
                let notices = try await AppServices.relay.proactiveNotices()
                try AppServices.store.adoptWeatherNotices(notices)
            } catch {
                await NetworkDiagnostics.shared.record(.init("weather.notices"), phase: "failed", error: error)
            }
        }
        pulling = task
        return task
    }
}

@MainActor enum WeatherRoute {
    private static var pending: EntityID?

    static func open(_ ledgerId: EntityID) {
        pending = ledgerId
        Task { @MainActor in
            await WeatherNotices.pull()?.value
            run(in: UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController as? UINavigationController }.first)
        }
    }

    static func run(in navigation: UINavigationController?) {
        guard let ledgerId = pending, let navigation, let home = navigation.rootHome else { return }
        if LedgerAccess.shared.isLocked(ledgerId) {
            Task { @MainActor in
                guard await LedgerAccess.shared.require([ledgerId]), pending == ledgerId else { return }
                run(in: navigation)
            }
            return
        }
        pending = nil
        guard let ledger = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: ledgerId.description) }), ledger.deletedAt == nil,
              let chat = try? ChatViewController(ledger: ledger) else { return }
        navigation.presentedViewController?.dismiss(animated: false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigation.setViewControllers([home, LedgerViewController(ledger: ledger), chat], animated: false)
    }
}

@MainActor @Observable
final class WeatherReminders {
    static let shared = WeatherReminders()

    private(set) var enabled = true

    func adopt(_ account: RelayAccount) {
        enabled = account.weatherReminders
    }

    func set(_ value: Bool) async throws {
        let previous = enabled
        enabled = value
        do {
            enabled = try await AppServices.relay.setWeatherReminders(value)
        } catch {
            enabled = previous
            throw error
        }
    }
}
