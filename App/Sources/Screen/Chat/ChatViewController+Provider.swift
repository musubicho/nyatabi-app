import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension ChatViewController {
    func openNotice() {
        if quotaExceeded, !composer.attachments.isEmpty || !BillingModel.shared.isPro {
            present(UIHostingController(rootView: ProStoreView(purchase: composer.attachments.isEmpty ? .pro : .credits) { [weak self] in
                self?.session.cloud?.clearQuota()
                self?.setNeedsUpdateProperties()
            }), animated: true)
            return
        }
        if AISource.needsSignIn { return present(LoginViewController(), animated: true) }
        navigationController?.pushViewController(AISource.settingsController(), animated: true)
    }

    private var isReadOnlyLedger: Bool {
        guard let ledger = session.scope.ledger else { return false }
        return (try? AppServices.store.writer.read { try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) ?? false
    }

    var quotaExceeded: Bool {
        guard session.cloud != nil else { return false }
        let status = BillingModel.shared.status
        if !composer.attachments.isEmpty {
            return status.map { ($0.images.resetsAt > Date() ? $0.images.remaining : $0.images.limit) + $0.imageCredits < composer.attachments.count }
                ?? ((session.cloud?.imageQuota?.resetsAt ?? .distantPast) > Date())
        }
        return (session.cloud?.quota?.resetsAt ?? .distantPast) > Date()
            || (status.map { $0.resetsAt > Date() && $0.percentUsed >= 100 } ?? false)
    }

    var quotaNotice: String? {
        guard quotaExceeded else { return nil }
        if !composer.attachments.isEmpty {
            let quota = session.cloud?.imageQuota
            let pro = quota?.isPro ?? BillingModel.shared.isPro
            let reset = quota?.resetsAt ?? BillingModel.shared.status?.images.resetsAt
            let time = reset.map { $0.formatted(.dateTime.month().day().hour().minute()) } ?? ""
            return pro ? String(localized: "Photo recognitions for this period are used up; resets \(time) · Buy more") : String(localized: "Today's free photo recognitions are used up; resets \(time) · Buy more")
        }
        let pro = session.cloud?.quota?.isPro ?? (BillingModel.shared.status?.plan == .pro)
        let resetsAt = session.cloud?.quota?.resetsAt ?? BillingModel.shared.status?.resetsAt
        let day = resetsAt.map { $0.formatted(.dateTime.month().day()) } ?? ""
        return pro ? String(localized: "AI quota for this period is used up. It resets when you renew on \(day).") : String(localized: "This month's free AI quota is used up. It resets on \(day) · Upgrade to Pro")
    }

    override func updateProperties() {
        super.updateProperties()
        composer.canSend = !quotaExceeded
        if session.fakeReply != nil {
            composer.notice = nil
            composer.isEnabled = true
        } else if isReadOnlyLedger {
            composer.notice = SyncWriteError.ledgerReadOnly.localizedDescription
            composer.noticeAction = nil
            composer.isEnabled = false
        } else if AISource.needsSignIn {
            composer.notice = AISource.signInNotice
            composer.noticeAction = String(localized: "Sign In")
            composer.isEnabled = true
        } else {
            let unavailable = AISource.unavailableReason ?? (session.cloud?.isUnavailable == true ? String(localized: "AI is temporarily unavailable") : nil)
            composer.notice = unavailable ?? quotaNotice
            composer.noticeAction = nil
            composer.isEnabled = unavailable == nil
        }
        if AISource.current == .lobehub {
            navigationItem.subtitle = "LobeHub · \(LobeHub.storedModel?.name ?? "LobeHub")"
        }
        #if DEBUG
        if AISource.current == .local {
            navigationItem.subtitle = String(localized: "Local AI · \(AgentSettings.load().model)")
        }
        #endif
    }
}
