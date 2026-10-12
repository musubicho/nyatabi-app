import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension ChatViewController {
    func openNotice() {
        if editingMessage != nil { return endEdit() }
        if quotaExceeded {
            present(UIHostingController(rootView: PaywallSheet(context: paywallContext) { [weak self] in
                self?.session.cloud?.clearQuota()
                self?.setNeedsUpdateProperties()
            }), animated: true)
            return
        }
        if AISource.needsSignIn { return present(LoginViewController(), animated: true) }
        navigationController?.pushViewController(AISource.settingsController(), animated: true)
    }

    var isReadOnlyLedger: Bool {
        guard let ledger = session.scope.ledger else { return false }
        return (try? session.store.writer.read { try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) ?? false
    }

    var quotaExceeded: Bool {
        guard session.cloud != nil else { return false }
        let status = BillingModel.shared.status
        if !composer.attachments.isEmpty {
            return status.map { ($0.images.resetsAt > Date() ? $0.images.remaining : $0.images.limit) + $0.imageCredits < composer.attachments.count }
                ?? ((session.cloud?.imageQuota?.resetsAt ?? .distantPast) > Date())
        }
        return (session.cloud?.quota?.resetsAt ?? .distantPast) > Date()
            || (status.map { $0.resetsAt > Date() && $0.percentUsed >= 100 && $0.chatCredits == 0 } ?? false)
    }

    var paywallContext: PaywallContext {
        let status = BillingModel.shared.status
        if composer.attachments.isEmpty {
            return .chatQuota(pro: session.cloud?.quota?.isPro ?? (status?.plan == .pro), resetsAt: session.cloud?.quota?.resetsAt ?? status?.resetsAt)
        }
        let quota = session.cloud?.imageQuota
        return .imageQuota(pro: quota?.isPro ?? BillingModel.shared.isPro, resetsAt: quota?.resetsAt ?? status?.images.resetsAt)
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
        return pro ? String(localized: "AI quota for this period is used up. It resets when you renew on \(day) · Buy more") : String(localized: "This month's free AI quota is used up. It resets on \(day) · Buy more or upgrade")
    }

    override func updateProperties() {
        super.updateProperties()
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
