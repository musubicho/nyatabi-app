import LedgerSync
import SwiftUI
import UIKit

extension ChatViewController {
    func openNotice() {
        if quotaExceeded, BillingModel.shared.status?.plan != .pro {
            present(UIHostingController(rootView: ProStoreView { [weak self] in
                self?.session.cloud?.clearQuota()
                self?.setNeedsUpdateProperties()
            }), animated: true)
            return
        }
        if AISource.needsSignIn { return present(LoginViewController(), animated: true) }
        navigationController?.pushViewController(AISource.settingsController(), animated: true)
    }

    var quotaExceeded: Bool {
        guard session.cloud != nil else { return false }
        return session.cloud?.quota != nil || (BillingModel.shared.status?.percentUsed ?? 0) >= 100
    }

    var quotaNotice: String? {
        guard quotaExceeded else { return nil }
        let pro = session.cloud?.quota?.isPro ?? (BillingModel.shared.status?.plan == .pro)
        let resetsAt = session.cloud?.quota?.resetsAt ?? BillingModel.shared.status?.resetsAt
        let day = resetsAt.map { $0.formatted(.dateTime.month().day()) } ?? ""
        return pro ? "本期 AI 额度已用完，\(day)续订后重置" : "本月免费 AI 额度已用完，\(day)恢复 · 升级到 Pro"
    }

    override func updateProperties() {
        super.updateProperties()
        if session.fakeReply != nil {
            composer.notice = nil
            composer.isEnabled = true
        } else if AISource.needsSignIn {
            composer.notice = "登录后继续对话 · 每月有免费额度"
            composer.noticeAction = "登录"
            composer.isEnabled = true
        } else {
            let unavailable = AISource.unavailableReason ?? (session.cloud?.isUnavailable == true ? "AI 暂不可用" : nil)
            composer.notice = unavailable ?? quotaNotice
            composer.noticeAction = nil
            composer.isEnabled = unavailable == nil && !quotaExceeded
        }
        if AISource.current == .lobehub {
            let name = LobeHub.storedModel?.name ?? "LobeHub"
            composer.modelTitle = name
            navigationItem.subtitle = "LobeHub · \(name)"
            return
        }
        #if DEBUG
        if AISource.current == .local {
            let model = AgentSettings.load().model
            composer.modelTitle = model
            navigationItem.subtitle = "本地 AI · \(model)"
            return
        }
        #endif
        composer.modelTitle = "Musubicho"
    }
}
