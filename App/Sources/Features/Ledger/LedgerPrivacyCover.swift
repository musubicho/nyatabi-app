import LedgerDomain
import SwiftUI
import UIKit

@MainActor final class LedgerPrivacyCover {
    private var host: UIHostingController<LedgerPrivacyView>?

    func hide() {
        host?.view.removeFromSuperview()
        host = nil
    }

    func show(in window: UIWindow, ids: Set<EntityID> = []) {
        hide()
        let host = UIHostingController(rootView: LedgerPrivacyView(ids: ids) { [weak self, weak window] in
            guard let navigation = window?.rootViewController as? UINavigationController, let home = navigation.viewControllers.first else { return }
            navigation.presentedViewController?.dismiss(animated: false)
            navigation.setViewControllers([home], animated: false)
            self?.hide()
        })
        host.view.frame = window.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.accessibilityViewIsModal = true
        window.addSubview(host.view)
        self.host = host
    }

    func resume(in window: UIWindow) {
        let ids = window.rootViewController?.ledgerAccessIds ?? []
        if ids.isDisjoint(with: LedgerAccess.shared.lockedIds) { hide() }
        else { show(in: window, ids: ids) }
    }
}

private struct LedgerPrivacyView: View {
    let ids: Set<EntityID>
    let goHome: () -> Void
    @State private var access = LedgerAccess.shared

    var body: some View {
        VStack(spacing: Spacing.l) {
            Text(ids.isEmpty ? String(localized: "Nyatabi") : String(localized: "Ledger locked")).font(.title2.weight(.semibold))
            if !ids.isEmpty {
                Text("Unlock to view this ledger.").foregroundStyle(.secondary)
                Button("Unlock Ledger") {
                    Task { _ = await access.require(ids) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(access.authenticating)
                .accessibilityIdentifier("ledger-unlock")
                Button("Back to Home", action: goHome)
                    .accessibilityIdentifier("ledger-lock-home")
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.pageBackground.ignoresSafeArea())
    }
}
