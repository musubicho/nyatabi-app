import LedgerSync
import UIKit

@MainActor
enum ServerUpgradeNotice {
    private static var checking: Task<Void, Never>?

    static func start() {
        AppServices.relay.onCompatibilityChanged { Task { @MainActor in await changed() } }
        Task { await changed() }
    }

    static func check() async {
        guard !DeveloperMode.isSandbox else { return }
        if let checking { return await checking.value }
        let task = Task {
            do { try await AppServices.relay.checkCompatibility() }
            catch { /* Network failures preserve the last known policy and leave local features available. */ }
            await changed()
        }
        checking = task
        await task.value
        checking = nil
    }

    private static func changed() async {
        guard !DeveloperMode.isSandbox else { return }
        let blocked = AppServices.relay.compatibility.requiresUpgrade
        CompanionShare.relayBaseURL = AppServices.relayBaseURL
        CompanionShare.serverRequiresUpgrade = blocked
        if blocked {
            await AppServices.sync.dropConnection()
            CloudCapsules.suspend()
        }
        showIfNeeded()
    }

    static func requireServerFeatures() -> Bool {
        guard AppServices.relay.compatibility.requiresUpgrade else { return true }
        Toast.show(String(localized: "Update Nyatabi to use this online feature."), style: .failure, action: String(localized: "Update"), perform: openStore)
        return false
    }

    static func openStore() {
        UIApplication.shared.open(URL(string: "https://apps.apple.com/app/id6816475346")!)
    }

    static func showIfNeeded() {
        let compatibility = AppServices.relay.compatibility
        guard !DeveloperMode.isSandbox, compatibility.shouldShowUpgradeNotice,
              let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }),
              let delegate = scene.delegate as? SceneDelegate, delegate.canShowServerUpgradeNotice,
              var presenter = delegate.window?.rootViewController else { return }
        while let presented = presenter.presentedViewController { presenter = presented }
        if let transition = presenter.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in showIfNeeded() }
            return
        }
        guard !(presenter is UIAlertController), !presenter.isBeingDismissed, !presenter.isBeingPresented else { return }
        let alert = UIAlertController(title: String(localized: "Update Nyatabi"),
                                      message: String(localized: "This version can no longer use Nyatabi's online features. Update to resume syncing and sharing. Your local ledgers and unsynced changes are kept."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Update"), style: .default) { _ in
            openStore()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Continue with Local Features"), style: .cancel))
        compatibility.acknowledgeUpgradeNotice()
        presenter.present(alert, animated: true)
    }
}
