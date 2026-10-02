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
            return "\(pro ? "本期" : "今日免费")图片识别额度不足，\(time)重置 · 加购额度"
        }
        let pro = session.cloud?.quota?.isPro ?? (BillingModel.shared.status?.plan == .pro)
        let resetsAt = session.cloud?.quota?.resetsAt ?? BillingModel.shared.status?.resetsAt
        let day = resetsAt.map { $0.formatted(.dateTime.month().day()) } ?? ""
        return pro ? "本期 AI 额度已用完，\(day)续订后重置" : "本月免费 AI 额度已用完，\(day)重置 · 升级 Pro"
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
            composer.noticeAction = "登录"
            composer.isEnabled = true
        } else {
            let unavailable = AISource.unavailableReason ?? (session.cloud?.isUnavailable == true ? "AI 暂不可用" : nil)
            composer.notice = unavailable ?? quotaNotice
            composer.noticeAction = nil
            composer.isEnabled = unavailable == nil
        }
        if AISource.current == .lobehub {
            navigationItem.subtitle = "LobeHub · \(LobeHub.storedModel?.name ?? "LobeHub")"
        }
        #if DEBUG
        if AISource.current == .local {
            navigationItem.subtitle = "本地 AI · \(AgentSettings.load().model)"
        }
        #endif
    }
}
