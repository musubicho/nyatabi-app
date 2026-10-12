import UIKit

extension ChatComposerView {
    func updateAccessories() -> Bool {
        let showsChips = leadingChip != nil || !attachments.isEmpty
        let hasNotice = !(notice ?? "").isEmpty
        let showsNotice = hasNotice && !noticeFloats
        let showsFloatingNotice = hasNotice && noticeFloats
        let changed = showsChips != shownChips || showsNotice != shownNotice || showsFloatingNotice != shownFloatingNotice
        shownChips = showsChips
        shownNotice = showsNotice
        shownFloatingNotice = showsFloatingNotice
        chipRowHeight.constant = showsChips ? 44 : 0
        chipDivider.isHidden = leadingChip == nil || attachments.isEmpty
        noticeHeight.constant = showsNotice ? ComposerNoticeView.height : 0
        floatingNoticeHeight.constant = showsFloatingNotice ? ComposerNoticeView.height : 0
        if showsChips {
            chipRow.isHidden = false
            trailingSlot.isHidden = false
        }
        if showsNotice {
            noticeView.configure(text: notice, action: noticeAction)
            noticeView.isHidden = false
        }
        if showsFloatingNotice {
            floatingNotice.notice.configure(text: notice, action: noticeAction)
            floatingNotice.isHidden = false
        }
        return changed
    }

    func settleAccessories(animated: Bool, completion: @escaping () -> Void) {
        let apply = { [self] in
            chipRow.alpha = shownChips ? 1 : 0
            trailingSlot.alpha = shownChips ? 1 : 0
            noticeView.alpha = shownNotice ? 1 : 0
            floatingNotice.isShown = shownFloatingNotice
        }
        let finish = { [self] in
            chipRow.isHidden = !shownChips
            trailingSlot.isHidden = !shownChips
            noticeView.isHidden = !shownNotice
            if !shownNotice { noticeView.configure(text: nil, action: nil) }
            floatingNotice.isHidden = !shownFloatingNotice
            if !shownFloatingNotice { floatingNotice.notice.configure(text: nil, action: nil) }
        }
        // A send hand-off flies the composer in a fixed frame with autoresizing on; laying out its new superview there would move it early.
        guard animated, window != nil, !translatesAutoresizingMaskIntoConstraints, !UIAccessibility.isReduceMotionEnabled else {
            apply()
            finish()
            return completion()
        }
        UIView.animate(springDuration: 0.35, bounce: 0.15, options: [.allowUserInteraction, .beginFromCurrentState]) {
            apply()
            self.superview?.layoutIfNeeded()
        } completion: { _ in
            finish()
            completion()
        }
    }
}
