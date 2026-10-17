import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

@MainActor
final class LedgerSyncChrome {
    private weak var controller: UIViewController?
    private let ledger: Ledger
    private let onReadOnly: (Bool) -> Void
    private let onClaimed: (String) -> Void
    private var observation: AnyDatabaseCancellable?
    private var banner: UIView?
    private var state: SyncLedgerState?

    init(controller: UIViewController, ledger: Ledger, onReadOnly: @escaping (Bool) -> Void, onClaimed: @escaping (String) -> Void) {
        self.controller = controller
        self.ledger = ledger
        self.onReadOnly = onReadOnly
        self.onClaimed = onClaimed
    }

    func attach() {
        observation = ValueObservation.tracking { [ledger] db in
            (try SyncLedger.fetchOne(db, key: ledger.id)?.state,
             try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id))
        }.start(in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] state, readOnly in
            self?.onReadOnly(readOnly)
            self?.render(state)
        }
    }

    // A local ledger only lacks "me" after a restore whose owner couldn't be worked out, so it asks the same way.
    func claimIfNeeded() {
        guard state == .active || state == nil,
              (try? AppServices.store.writer.read { try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) == false,
              let controller, controller.presentedViewController == nil,
              (try? AppServices.store.hasClaimed(ledgerId: ledger.id)) == false else { return }
        let sheet = UIHostingController(rootView: ClaimParticipantView(ledgerId: ledger.id, ledgerName: ledger.name) { [weak self, weak controller] name in
            controller?.dismiss(animated: true)
            self?.onClaimed(name)
        })
        sheet.isModalInPresentation = true
        controller.present(sheet, animated: true)
    }

    private func render(_ state: SyncLedgerState?) {
        self.state = state
        guard let controller else { return }
        if state == .removed, banner == nil {
            let host = UIHostingController(rootView: ReadOnlyBanner { [weak self] in self?.discard() })
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            controller.addChild(host)
            controller.view.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor),
                host.view.bottomAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.bottomAnchor),
            ])
            host.didMove(toParent: controller)
            banner = host.view
        } else if state != .removed {
            banner?.removeFromSuperview()
            banner = nil
        }
        if state == .active || state == nil { claimIfNeeded() }
    }

    private func discard() {
        try? AppServices.store.discardLocalCopy(ledgerId: ledger.id)
        controller?.navigationController?.popToRootViewController(animated: true)
    }
}

private struct ReadOnlyBanner: View {
    var onDiscard: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "lock.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
                .frame(width: 32, height: 32)
                .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            Text("You're no longer a member and can only view")
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Delete Local Copy", role: .destructive, action: onDiscard)
                .font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .glassEffect(.regular, in: .rect(corners: .concentric(minimum: .fixed(32)), isUniform: true))
        .padding(.horizontal, Spacing.l)
        .padding(.bottom, Spacing.s)
    }
}
