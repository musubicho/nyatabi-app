import LedgerPersistence
import UIKit

extension ChatViewController {
    static let unannouncedKinds: Set<MessageKind> = [.compaction, .executionLocation, .memoryUsed, .memoryWritten]

    func configureJumpButton() {
        jumpButton.configuration = jumpConfiguration
        jumpButton.accessibilityLabel = String(localized: "Scroll to Bottom")
        jumpButton.accessibilityIdentifier = "chat-scroll-bottom"
        jumpButton.alpha = 0
        jumpButton.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        jumpButton.addAction(UIAction { [weak self] _ in self?.jumpToBottom() }, for: .primaryActionTriggered)
        jumpButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(jumpButton)
        jumpBottom = jumpButton.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([jumpButton.centerXAnchor.constraint(equalTo: view.centerXAnchor), jumpBottom])
    }

    private var jumpTitle: String? {
        unseenCount > 0 ? String(localized: "\(unseenCount) new messages") : nil
    }

    private var jumpConfiguration: UIButton.Configuration {
        var config = UIButton.Configuration.glass()
        config.cornerStyle = .capsule
        guard let title = jumpTitle else {
            config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium))
            return config
        }
        config.title = title
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(.subheadline, weight: .semibold)
            return attributes
        }
        config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(.footnote, weight: .semibold)))
        config.imagePlacement = .trailing
        config.imagePadding = Spacing.xs
        config.baseForegroundColor = .accent
        return config
    }

    private func jumpToBottom() {
        pinnedToBottom = true
        updateBottomInset()
        collectionView.preservedOffset = nil
        collectionView.setContentOffset(CGPoint(x: 0, y: bottomOffset), animated: true)
    }

    func updateJumpButton() {
        let distance = bottomOffset - collectionView.contentOffset.y
        let shows = !pinnedToBottom && (unseenCount > 0 || distance > collectionView.bounds.height / 4)
        guard shows != (jumpButton.alpha > 0) else { return }
        jumpButton.isUserInteractionEnabled = shows
        if shows {
            UIView.performWithoutAnimation {
                jumpButton.configuration = jumpConfiguration
                jumpButton.layoutIfNeeded()
            }
        }
        UIView.animate(springDuration: 0.3, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.jumpButton.alpha = shows ? 1 : 0
            self.jumpButton.transform = shows ? .identity : CGAffineTransform(scaleX: 0.8, y: 0.8)
        }
    }

    func updateJumpButtonContent() {
        guard isViewLoaded else { return }
        let title = jumpTitle
        jumpButton.accessibilityLabel = title ?? String(localized: "Scroll to Bottom")
        // The count only clears on the way back to the bottom; the capsule keeps its text while it fades out instead of shrinking mid-fade.
        guard title != nil || jumpButton.alpha == 0 else { return }
        let apply = { [self] in
            jumpButton.configuration = jumpConfiguration
            view.layoutIfNeeded()
        }
        guard jumpButton.alpha > 0, view.window != nil else { return UIView.performWithoutAnimation(apply) }
        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: jumpButton, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
        } else {
            UIView.animate(springDuration: 0.35, bounce: 0.15, options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
        }
    }
}
