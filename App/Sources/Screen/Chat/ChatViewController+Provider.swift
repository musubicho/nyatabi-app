import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension ChatViewController {
    func openNotice() {
        if editingMessage != nil { return endEdit() }
        if quotaExceeded {
            present(PaywallViewController(context: paywallContext, onFinish: { [weak self] in
                self?.session.cloud?.clearQuota()
                self?.setNeedsUpdateProperties()
            }), animated: true)
            return
        }
        if AISource.needsSignIn { return presentSignIn(style: .full) }
        navigationController?.pushViewController(AISource.settingsController(), animated: true)
    }

    var isReadOnlyLedger: Bool {
        guard let ledger = session.scope.ledger else { return false }
        return (try? session.store.writer.read { try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) ?? false
    }

    var quotaExceeded: Bool {
        guard session.cloud != nil else { return false }
        if let status = BillingModel.shared.status {
            return status.availablePoints() < BillingStatus.pointsNeeded(photos: composer.attachments.count)
        }
        return session.cloud?.quota.map { ($0.resetsAt ?? .distantFuture) > Date() } ?? false
    }

    private var refillsAt: Date? {
        BillingModel.shared.status.map { $0.subscribed ? $0.resetsAt : nil } ?? session.cloud?.quota?.resetsAt
    }

    var paywallContext: PaywallContext { AIQuotaNotice.paywall(refillsAt: refillsAt) }

    var quotaNotice: String? {
        guard quotaExceeded else { return nil }
        return AIQuotaNotice.text(refillsAt: refillsAt)
    }

    // A reply that just failed on an expired session asks for sign-in right away, then retries that reply.
    private func askSignInIfSessionLapsed() {
        guard signInWasNeeded == false, AccountModel.shared.isSessionExpired, view.window != nil, presentedViewController == nil else { return }
        presentSignIn { [weak self] in self?.retryLatestFailure() }
    }

    func retryLatestFailure() {
        guard let latest = messages.values.max(by: { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }),
              latest.status == .failed else { return }
        withAIConsent { [weak self] in try? self?.session.retry(latest) }
    }

    override func updateProperties() {
        super.updateProperties()
        defer { signInWasNeeded = AISource.needsSignIn }
        let currentLedger = session.scope.ledger.flatMap { ledger in
            try? session.store.writer.read { try Ledger.fetchOne($0, key: ledger.id) }
        }
        let completed = currentLedger?.archivedAt != nil
        composer.showsAttachments = !isReadOnlyLedger
        composer.attachmentActions = editingMessage == nil ? composer.attachmentMenuActions : { [weak composer] in
            composer.map { [$0.placesPicker.action] } ?? []
        }
        composer.showsLocation = !isReadOnlyLedger
        composer.placeholder = currentLedger.map { ChatScope.ledger($0).placeholder } ?? session.scope.placeholder
        composer.canSend = !quotaExceeded
        composer.noticeFloats = editingMessage == nil
        if session.fakeReply != nil {
            composer.notice = nil
            composer.isEnabled = true
        } else if let ledger = session.scope.ledger,
                  (try? session.store.writer.read { try LedgerStore.isLedgerMembershipReadOnly($0, ledgerId: ledger.id) }) != false {
            composer.notice = SyncWriteError.ledgerReadOnly.localizedDescription
            composer.noticeAction = nil
            composer.isEnabled = false
        } else if AISource.needsSignIn {
            askSignInIfSessionLapsed()
            composer.notice = AISource.signInNotice
            composer.noticeAction = String(localized: "Sign In")
            composer.isEnabled = true
        } else {
            let setupReason = AISource.unavailableReason
            let unavailable = setupReason ?? (session.cloud?.isUnavailable == true ? String(localized: "AI is temporarily unavailable") : nil)
            composer.notice = unavailable ?? quotaNotice ?? (completed ? String(localized: "Completed · Read-only analysis") : nil)
            composer.noticeAction = setupReason != nil ? String(localized: "Settings") : nil
            composer.isEnabled = unavailable == nil
        }
        if editingMessage != nil {
            composer.notice = String(localized: "Editing · Sending replaces the reply below")
            composer.noticeAction = String(localized: "Cancel")
        }
        #if DEBUG
        if PromoScene.launched != nil { return }
        #endif
        if AISource.current == .lobehub {
            navigationItem.subtitle = "LobeHub · \(LobeHub.storedModel?.name ?? "LobeHub")"
        }
        if AISource.current == .local {
            navigationItem.subtitle = String(localized: "Local AI · \(AgentSettings.load().model)")
        }
    }
}
