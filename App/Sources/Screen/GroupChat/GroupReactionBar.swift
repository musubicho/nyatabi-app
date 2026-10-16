import UIKit

// Floats above the system context menu while it is open. UIContextMenuInteraction has no public accessory slot, so the bar
// lives in its own window that only takes touches on the capsule; the actions stay a real UIMenu.
@MainActor
final class GroupReactionBar {
    private static let button: CGFloat = 44
    private static let inset: CGFloat = 4
    private static let height = button + inset * 2
    private static let width = button * CGFloat(GroupRow.emoji.count) + 2 * CGFloat(GroupRow.emoji.count - 1) + inset * 2

    var onPick: (String) -> Void = { _ in }
    private var window: GroupReactionWindow?

    var isShown: Bool { window != nil }

    func show(selected: Set<String>, source: CGRect, in scene: UIWindowScene, mine: Bool) {
        let window = window ?? GroupReactionWindow(windowScene: scene)
        window.windowLevel = .alert
        window.backgroundColor = .clear
        window.isHidden = false
        self.window = window
        let capsule = makeCapsule(selected: selected)
        window.capsule?.removeFromSuperview()
        window.capsule = capsule
        window.addSubview(capsule)
        let (frame, above) = frame(around: source, in: window, mine: mine)
        capsule.frame = frame
        capsule.alpha = 0
        capsule.transform = CGAffineTransform(translationX: 0, y: above ? 10 : -10).scaledBy(x: 0.9, y: 0.9)
        UIView.animate(springDuration: 0.35, bounce: 0.25) {
            capsule.alpha = 1
            capsule.transform = .identity
        }
    }

    func hide() {
        guard let window else { return }
        self.window = nil
        UIView.animate(withDuration: 0.15) {
            window.capsule?.alpha = 0
        } completion: { _ in
            window.isHidden = true
        }
    }

    private func frame(around source: CGRect, in window: UIWindow, mine: Bool) -> (CGRect, above: Bool) {
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        let x = mine ? source.maxX - Spacing.l - Self.width : source.minX + Spacing.l + 32 + Spacing.s
        let clampedX = min(max(x, safe.minX + Spacing.s), safe.maxX - Spacing.s - Self.width)
        // The system opens the menu below a preview in the upper half of the screen and above one in the lower half; the
        // bar takes the other side.
        let above = source.midY < window.bounds.midY
        var y = above ? source.minY - Spacing.s - Self.height : source.maxY + Spacing.s
        y = min(max(y, safe.minY + Spacing.s), safe.maxY - Spacing.s - Self.height)
        return (CGRect(x: clampedX, y: y, width: Self.width, height: Self.height), above)
    }

    private func makeCapsule(selected: Set<String>) -> UIView {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        let capsule = UIVisualEffectView(effect: glass)
        capsule.cornerConfiguration = .capsule()
        capsule.accessibilityIdentifier = "group-reaction-bar"
        let stack = UIStackView()
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        for emoji in GroupRow.emoji {
            stack.addArrangedSubview(emojiButton(emoji, on: selected.contains(emoji)))
        }
        capsule.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: capsule.contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: capsule.contentView.centerYAnchor),
        ])
        return capsule
    }

    private func emojiButton(_ emoji: String, on: Bool) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.attributedTitle = AttributedString(emoji, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 28)]))
        configuration.contentInsets = .zero
        configuration.background.cornerRadius = Self.button / 2
        configuration.background.backgroundColor = on ? UIColor.accent.withAlphaComponent(0.14) : .clear
        let button = UIButton(configuration: configuration)
        button.configurationUpdateHandler = { button in
            UIView.animate(springDuration: 0.2, bounce: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
                button.transform = button.isHighlighted ? CGAffineTransform(scaleX: 1.25, y: 1.25) : .identity
            }
        }
        button.accessibilityLabel = emoji
        button.accessibilityTraits.insert(on ? .selected : [])
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.button),
            button.heightAnchor.constraint(equalToConstant: Self.button),
        ])
        button.addAction(UIAction { [weak self] _ in self?.onPick(emoji) }, for: .primaryActionTriggered)
        return button
    }
}

private final class GroupReactionWindow: UIWindow {
    weak var capsule: UIView?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let capsule, capsule.frame.contains(point) else { return nil }
        return super.hitTest(point, with: event)
    }
}
