import GRDB
import LedgerDomain
import LocalAuthentication
import SwiftUI
import UIKit

@MainActor final class LedgerPrivacyCover {
    private var host: UIHostingController<LedgerPrivacyView>?
    var promptOnResume = false
    var isVisible: Bool { host != nil }

    func hide() {
        host?.view.removeFromSuperview()
        host = nil
    }

    func show(in window: UIWindow, ids: Set<EntityID> = []) {
        hide()
        let ledger = ids.count == 1 ? ids.first.flatMap(Self.ledger) : nil
        let host = UIHostingController(rootView: LedgerPrivacyView(ids: ids, ledger: ledger) { [weak self, weak window] in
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
        let prompt = promptOnResume
        promptOnResume = false
        if ids.isDisjoint(with: LedgerAccess.shared.lockedIds) { return hide() }
        show(in: window, ids: ids)
        if prompt, !LedgerAccess.shared.authenticating {
            Task { _ = await LedgerAccess.shared.require(ids) }
        }
    }

    private static func ledger(_ id: EntityID) -> Ledger? {
        try? AppServices.store.writer.read { try Ledger.fetchOne($0, key: id.description) }
    }
}

private struct LedgerPrivacyView: View {
    let ids: Set<EntityID>
    let ledger: Ledger?
    let goHome: () -> Void
    @State private var access = LedgerAccess.shared

    var body: some View {
        Group {
            if ids.isEmpty { snapshot } else { locked }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.pageBackground.ignoresSafeArea())
    }

    private var snapshot: some View {
        VStack(spacing: Spacing.l) {
            Image(decorative: "LockMascot").resizable().scaledToFit().frame(width: 120, height: 120)
            BrandWordmark(height: 28)
        }
    }

    private var locked: some View {
        VStack(spacing: Spacing.m) {
            art.padding(.bottom, Spacing.xs)
            Text(ledger?.name ?? String(localized: "Ledger locked"))
                .font(.system(.title2, design: .rounded, weight: .bold))
                .multilineTextAlignment(.center)
            Text(ledger == nil ? LocalizedStringKey("Unlock to see this page.") : "Unlock to see its expenses, chats and receipts.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            VStack(spacing: Spacing.s) {
                Button {
                    Task { _ = await access.require(ids) }
                } label: {
                    if let symbol = Self.biometrySymbol { Label("Unlock", systemImage: symbol) } else { Text("Unlock") }
                }
                .buttonStyle(.capsule(.primary))
                .disabled(access.authenticating)
                .accessibilityIdentifier("ledger-unlock")
                Button("Back to Home", action: goHome)
                    .buttonStyle(.capsule(.neutral))
                    .accessibilityIdentifier("ledger-lock-home")
            }
            .padding(.top, Spacing.s)
        }
        .padding(.bottom, 40)
    }

    @ViewBuilder private var art: some View {
        if let ledger {
            Image(decorative: "cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name))
                .resizable().scaledToFit()
                .frame(width: 104, height: 104)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.onAccent)
                        .frame(width: 34, height: 34)
                        .background(Color.accentColor, in: Circle())
                        .overlay(Circle().strokeBorder(Color.pageBackground, lineWidth: 3).padding(-3))
                        .offset(x: 4, y: 2)
                }
        } else {
            Image(decorative: "LockMascot").resizable().scaledToFit().frame(width: 140, height: 140)
        }
    }

    private static var biometrySymbol: String? {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch context.biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: nil
        }
    }
}
