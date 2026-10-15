import UIKit

final class DropletMenu: UIView, UIGestureRecognizerDelegate {
    enum Anchor { case bottom, top }

    struct Tuning: Equatable {
        var gap: CGFloat = 24
        var flightDuration: TimeInterval = 0.55
        var flightBounce: CGFloat = 0.3
        var startScale: CGFloat = 0.4
        var sizeDuration: TimeInterval = 0.5
        var sizeBounce: CGFloat = 0.2
        var iconDelay: TimeInterval = 0.12
        var stretch = true
        var pressSquash = true
        var baseShrink: CGFloat = 0.08
        var flightSpacing: CGFloat = 36
        var spacingHold: TimeInterval = 0.25
        var spacingRelax: TimeInterval = 0.35
        var restingSpacing: CGFloat = 8
        var labelOffset: TimeInterval = -0.1
        var labelShift: CGFloat = 12
        var labelDuration: TimeInterval = 0.28
        var scrimAlpha: CGFloat = 0.85

        var settleTime: TimeInterval { flightDuration }
    }

    private struct Droplet {
        let glass: UIVisualEffectView
        let icon: UIImageView
        let label: UILabel
        let target: CGRect
        var flight: UIViewPropertyAnimator?
        var size: UIViewPropertyAnimator?
    }

    static var tuning = Tuning()
    static var animationSpeed = 1.0

    private static let labelGap: CGFloat = 12

    private let tuning: Tuning
    private let container: UIVisualEffectView
    private let base = UIVisualEffectView(effect: DropletMenu.glass())
    private let closeButton = UIButton(type: .system)
    private let source: UIView
    private let start: CGRect
    private let shift: CGFloat
    private var droplets: [Droplet] = []
    private var rows: [UIButton] = []
    private var isClosing = false
    private var reopenedByPress = false
    private var transition = 0

    @discardableResult
    static func present(_ actions: [UIAction], from source: UIView, glyph: UIImage?, anchor: Anchor = .bottom) -> DropletMenu? {
        guard let window = source.window, !actions.isEmpty else { return nil }
        let menu = DropletMenu(actions: actions, source: source, glyph: glyph, anchor: anchor, window: window)
        menu.open()
        return menu
    }

    private init(actions: [UIAction], source: UIView, glyph: UIImage?, anchor: Anchor, window: UIWindow) {
        let tuning = Self.tuning
        self.tuning = tuning
        self.source = source
        container = UIVisualEffectView(effect: Self.containerEffect(spacing: tuning.flightSpacing))
        let origin = source.convert(source.bounds, to: window)
        let side = origin.height
        let startSide = side * min(tuning.startScale, (side - 4) / side)
        start = CGRect(x: origin.midX - startSide / 2, y: origin.midY - startSide / 2, width: startSide, height: startSide)
        shift = anchor == .bottom ? -tuning.labelShift : tuning.labelShift
        super.init(frame: window.bounds)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        accessibilityViewIsModal = true
        let outsideTap = UITapGestureRecognizer(target: self, action: #selector(dismissFromOutside))
        outsideTap.delegate = self
        addGestureRecognizer(outsideTap)

        container.frame = bounds
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(container)

        base.frame = origin
        base.cornerConfiguration = .capsule()
        closeButton.setImage(glyph, for: .normal)
        closeButton.tintColor = .label
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.frame = base.bounds
        closeButton.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        closeButton.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .primaryActionTriggered)
        // Reopen on touch-down while closing: the menu removes itself before a normal tap's touch-up arrives.
        closeButton.addAction(UIAction { [weak self] _ in self?.reopenOnPress() }, for: .touchDown)
        closeButton.addAction(UIAction { [weak self] _ in self?.reopenedByPress = false }, for: [.touchUpOutside, .touchCancel])
        base.contentView.addSubview(closeButton)

        let font = UIFontMetrics(forTextStyle: .body).appScaledFont(for: .systemFont(ofSize: 17, weight: .medium))
        for (index, action) in actions.enumerated() {
            let step = CGFloat(index) * (side + tuning.gap)
            let y = anchor == .bottom ? origin.minY - tuning.gap - side - step : origin.maxY + tuning.gap + step
            let target = CGRect(x: origin.midX - side / 2, y: y, width: side, height: side)
            let enabled = !action.attributes.contains(.disabled)
            let tint: UIColor = !enabled ? .tertiaryLabel : action.attributes.contains(.destructive) ? .systemRed : .label

            let glass = UIVisualEffectView(effect: Self.glass())
            glass.frame = start
            glass.cornerConfiguration = .capsule()
            let icon = UIImageView(image: action.image)
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
            icon.tintColor = tint
            icon.contentMode = .center
            icon.frame = glass.bounds
            icon.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            icon.alpha = 0
            glass.contentView.addSubview(icon)
            container.contentView.addSubview(glass)

            let label = UILabel()
            label.text = action.title
            label.font = font
            label.adjustsFontForContentSizeCategory = true
            label.textColor = tint
            let room = anchor == .bottom ? bounds.width - 16 - target.maxX - Self.labelGap : target.minX - Self.labelGap - 16
            let width = min(label.intrinsicContentSize.width, max(room, 0))
            let labelX = anchor == .bottom ? target.maxX + Self.labelGap : target.minX - Self.labelGap - width
            label.frame = CGRect(x: labelX, y: target.minY, width: width, height: side)
            label.alpha = 0
            label.transform = CGAffineTransform(translationX: shift, y: 0)
            addSubview(label)

            let row = UIButton(type: .custom)
            row.frame = target.union(label.frame)
            row.accessibilityLabel = action.title
            row.isEnabled = enabled
            row.addAction(UIAction { [weak self, weak row] _ in self?.close { action.performWithSender(row, target: nil) } }, for: .primaryActionTriggered)
            addSubview(row)
            rows.append(row)
            droplets.append(Droplet(glass: glass, icon: icon, label: label, target: target))
        }
        container.contentView.addSubview(base)
        window.addSubview(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    private static func glass() -> UIGlassEffect {
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        return glass
    }

    private static func containerEffect(spacing: CGFloat) -> UIGlassContainerEffect {
        let effect = UIGlassContainerEffect()
        effect.spacing = spacing
        return effect
    }

    // Add a new target to the running spring instead of restarting it at zero velocity.
    // Old transition completions must not advance a superseded close/open sequence.
    @discardableResult
    private func animate(_ duration: TimeInterval, bounce: CGFloat? = nil,
                         curve: UIView.AnimationCurve = .easeInOut, delay: TimeInterval = 0,
                         retargeting current: UIViewPropertyAnimator? = nil,
                         changes: @escaping () -> Void, completion: (() -> Void)? = nil) -> UIViewPropertyAnimator {
        let transition = transition
        let animator: UIViewPropertyAnimator
        if let current, current.state == .active {
            animator = current
        } else if let bounce {
            animator = UIViewPropertyAnimator(duration: duration / Self.animationSpeed, dampingRatio: 1 - bounce)
        } else {
            animator = UIViewPropertyAnimator(duration: duration / Self.animationSpeed, curve: curve)
        }
        animator.addAnimations(changes)
        animator.addCompletion { [weak self] position in
            guard position == .end, self?.transition == transition else { return }
            completion?()
        }
        if animator.state == .inactive { animator.startAnimation(afterDelay: delay / Self.animationSpeed) }
        return animator
    }

    private func toggle() {
        guard isUserInteractionEnabled else { return }
        if reopenedByPress {
            reopenedByPress = false
            return
        }
        if isClosing { open() } else { close() }
    }

    private func reopenOnPress() {
        guard isClosing, isUserInteractionEnabled else { return }
        reopenedByPress = true
        open()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let candidate = view, candidate !== self {
            if candidate is UIControl { return false }
            view = candidate.superview
        }
        return true
    }

    private func open() {
        let reopening = isClosing
        transition += 1
        isClosing = false
        rows.forEach { $0.isUserInteractionEnabled = true }
        let tuning = tuning
        source.alpha = 0
        animate(0.24) { self.backgroundColor = UIColor.pageBackground.withAlphaComponent(tuning.scrimAlpha) }
        animate(0.42, bounce: 0.3) { self.closeButton.transform = CGAffineTransform(rotationAngle: .pi / 4) }
        defer { UIAccessibility.post(notification: .screenChanged, argument: rows.first) }

        if UIAccessibility.isReduceMotionEnabled {
            container.effect = Self.containerEffect(spacing: tuning.restingSpacing)
            for droplet in droplets {
                droplet.glass.transform = .identity
                droplet.glass.frame = droplet.target
                droplet.glass.effect = nil
                droplet.label.transform = .identity
            }
            animate(0.2) {
                for droplet in self.droplets {
                    droplet.glass.effect = Self.glass()
                    droplet.icon.alpha = 1
                    droplet.label.alpha = 1
                }
            }
            return
        }

        if reopening {
            animate(0.2) { self.base.transform = .identity }
        } else if tuning.pressSquash || tuning.baseShrink > 0 {
            let squash = tuning.pressSquash ? (1.12, 0.86, 0.95, 1.06) : (1, 1, 1, 1)
            let shrink = 1 - tuning.baseShrink
            let recover = 1 - tuning.baseShrink / 2
            animate(0.42 * 0.25) {
                self.base.transform = CGAffineTransform(scaleX: squash.0 * shrink, y: squash.1 * shrink)
            } completion: {
                self.animate(0.42 * 0.35) {
                    self.base.transform = CGAffineTransform(scaleX: squash.2 * recover, y: squash.3 * recover)
                } completion: {
                    self.animate(0.42 * 0.4) { self.base.transform = .identity }
                }
            }
        }
        animate(tuning.spacingRelax, curve: .easeIn, delay: reopening ? 0 : tuning.spacingHold) {
            self.container.effect = Self.containerEffect(spacing: tuning.restingSpacing)
        }
        for (index, droplet) in droplets.enumerated() {
            let glass = droplet.glass, target = droplet.target
            droplets[index].flight = animate(tuning.flightDuration, bounce: tuning.flightBounce, retargeting: droplet.flight) { glass.center = CGPoint(x: target.midX, y: target.midY) }
            droplets[index].size = animate(tuning.sizeDuration, bounce: tuning.sizeBounce, retargeting: droplet.size) {
                glass.bounds.size = target.size
                // Keep capsule geometry in the same transaction as its bounds animation.
                glass.layoutIfNeeded()
            }
            if reopening {
                animate(tuning.sizeDuration, bounce: tuning.sizeBounce) { glass.transform = .identity }
            } else if tuning.stretch {
                animate(tuning.flightDuration * 0.3) {
                    glass.transform = CGAffineTransform(scaleX: 0.84, y: 1.2)
                } completion: {
                    self.animate(tuning.flightDuration * 0.35) {
                        glass.transform = CGAffineTransform(scaleX: 1.08, y: 0.94)
                    } completion: {
                        self.animate(tuning.flightDuration * 0.35) { glass.transform = .identity }
                    }
                }
            }
            animate(0.16, delay: reopening ? 0 : tuning.iconDelay) { droplet.icon.alpha = 1 }
            animate(tuning.labelDuration, curve: .easeOut, delay: reopening ? 0 : max(0, tuning.settleTime + tuning.labelOffset)) {
                droplet.label.alpha = 1
                droplet.label.transform = .identity
            }
        }
    }

    @objc private func dismissFromOutside() { close() }

    private func close(then completion: (() -> Void)? = nil) {
        guard !isClosing else { return }
        transition += 1
        isClosing = true
        // A selected action commits dismissal; an ordinary close can still reverse.
        isUserInteractionEnabled = completion == nil
        rows.forEach { $0.isUserInteractionEnabled = false }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        animate(0.09) {
            for droplet in self.droplets {
                droplet.label.alpha = 0
                droplet.label.transform = CGAffineTransform(translationX: self.shift, y: 0)
                droplet.icon.alpha = 0
            }
        }
        animate(0.36, bounce: 0.2) { self.closeButton.transform = .identity }
        animate(0.2) { self.base.transform = .identity }
        animate(0.24, delay: reduceMotion ? 0 : 0.14) { self.backgroundColor = .clear }
        let finish = {
            self.transition += 1
            self.source.alpha = 1
            self.removeFromSuperview()
            completion?()
        }
        if reduceMotion {
            animate(0.2) { self.droplets.forEach { $0.glass.effect = nil } } completion: { finish() }
            return
        }
        animate(0.2) { self.container.effect = Self.containerEffect(spacing: self.tuning.flightSpacing) }
        var remaining = droplets.count * 2
        let arrived = {
            remaining -= 1
            guard remaining == 0 else { return }
            self.animate(0.1, curve: .easeOut) {
                self.droplets.forEach { $0.glass.transform = CGAffineTransform(scaleX: 0.01, y: 0.01) }
            } completion: { finish() }
        }
        for (index, droplet) in droplets.enumerated() {
            droplets[index].flight = animate(0.3, bounce: 0, retargeting: droplet.flight) {
                droplet.glass.center = CGPoint(x: self.start.midX, y: self.start.midY)
            } completion: { arrived() }
            droplets[index].size = animate(0.3, bounce: 0, retargeting: droplet.size) {
                droplet.glass.bounds.size = self.start.size
                droplet.glass.transform = .identity
                droplet.glass.layoutIfNeeded()
            } completion: { arrived() }
        }
    }
}
