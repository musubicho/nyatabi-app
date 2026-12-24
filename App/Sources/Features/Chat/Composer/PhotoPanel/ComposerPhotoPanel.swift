import UIKit

extension ComposerPhotoPicker {
    static func presentPanel(for composer: ChatComposerView) {
        guard let presenter = composer.presenter else { return }
        let remaining = composer.attachmentLimit - composer.attachmentCount
        let panel = PhotoPanelViewController(limit: remaining, attachmentLimit: composer.attachmentLimit)
        panel.onBack = { [weak composer] in composer?.showAttachmentMenu() }
        panel.onPick = { [weak composer] picks, source in
            guard let composer else { return }
            var last: ComposerAttachment?
            for pick in picks {
                guard let attachment = ComposerAttachment(pick.image, capturedAt: pick.capturedAt ?? Date()) else { continue }
                guard composer.addAttachment(attachment) else { break }
                last = attachment
            }
            if let last, let source { PhotoPanelHandoff.fly(source.image, from: source.frame, into: composer, attachmentId: last.id) }
        }
        presenter.present(panel, animated: false)
    }
}

@MainActor
enum PhotoPanelHandoff {
    static func fly(_ image: UIImage, from frame: CGRect, into composer: ChatComposerView, attachmentId: UUID) {
        guard !UIAccessibility.isReduceMotionEnabled, let window = composer.window else { return }
        window.layoutIfNeeded()
        guard let chip = composer.chipStack.arrangedSubviews.first(where: { ($0 as? ComposerAttachmentChip)?.attachmentId == attachmentId }) else { return }
        // addAttachment scrolls the row to its last chip with an animation; aim where that chip will settle.
        let row = composer.chipRow
        let settled = max(-row.adjustedContentInset.left, row.contentSize.width + row.adjustedContentInset.right - row.bounds.width)
        let content = chip.convert(chip.bounds, to: row)
        let settledInRow = content.offsetBy(dx: row.contentOffset.x - settled, dy: 0)
        let chipFrame = row.convert(settledInRow, to: window)
        // The chip draws its 24pt round thumbnail 4pt in from its leading edge.
        let target = CGRect(x: chipFrame.minX + 4, y: chipFrame.midY - 12, width: 24, height: 24)
        let flyer = UIImageView(image: image)
        flyer.contentMode = .scaleAspectFill
        flyer.clipsToBounds = true
        flyer.frame = frame
        flyer.layer.cornerRadius = PhotoPanelMetrics.cellRadius
        flyer.layer.cornerCurve = .continuous
        window.addSubview(flyer)
        chip.alpha = 0
        // A fixed-length animator: a spring's completion waits for it to settle, which leaves the chip hidden too long.
        let animator = UIViewPropertyAnimator(duration: 0.45, dampingRatio: 0.88) {
            flyer.frame = target
            flyer.layer.cornerRadius = 12
        }
        animator.addCompletion { _ in
            chip.alpha = 1
            flyer.removeFromSuperview()
        }
        animator.startAnimation()
    }
}
