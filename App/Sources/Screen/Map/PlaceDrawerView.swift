import UIKit

final class PlaceDrawerView: UIView {
    enum Detent: CaseIterable { case compact, medium, tall }

    let contentView = UIView()
    var onDetentChange: (Detent) -> Void = { _ in }
    weak var scrollView: UIScrollView?
    var detents: [Detent] = Detent.allCases {
        didSet { if !detents.contains(detent) { setDetent(detents.first ?? .compact, animated: true) } }
    }
    var compactHeight: CGFloat = 220 {
        didSet { if abs(compactHeight - oldValue) > 0.5 { applyHeight(animated: false) } }
    }
    private(set) var detent: Detent = .compact
    private let glass = UIVisualEffectView(effect: UIGlassEffect())
    private let grabber = UIView()
    private let handle = DrawerHandle()
    private var heightConstraint: NSLayoutConstraint!
    private var startHeight: CGFloat = 0
    private var dragsDrawer: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "place-panel"
        glass.cornerConfiguration = .uniformCorners(radius: .fixed(32))
        layer.cornerRadius = 32
        layer.cornerCurve = .continuous
        grabber.backgroundColor = .tertiaryLabel
        grabber.layer.cornerRadius = 2.5
        grabber.isUserInteractionEnabled = false
        handle.drawer = self
        for subview in [glass, contentView, grabber, handle] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        heightConstraint = heightAnchor.constraint(equalToConstant: compactHeight)
        heightConstraint.priority = .defaultHigh - 50
        NSLayoutConstraint.activate([
            heightConstraint,
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentView.topAnchor.constraint(equalTo: topAnchor),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
            grabber.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            grabber.centerXAnchor.constraint(equalTo: centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 36),
            grabber.heightAnchor.constraint(equalToConstant: 5),
            handle.topAnchor.constraint(equalTo: topAnchor),
            handle.centerXAnchor.constraint(equalTo: centerXAnchor),
            handle.widthAnchor.constraint(equalToConstant: 96),
            handle.heightAnchor.constraint(equalToConstant: 20),
        ])
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.delegate = self
        addGestureRecognizer(pan)
        applyBackground()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setDetent(_ value: Detent, animated: Bool) {
        let target = detents.contains(value) ? value : detents.first ?? .compact
        let changed = target != detent
        detent = target
        applyHeight(animated: animated)
        applyBackground()
        if changed { onDetentChange(target) }
    }

    func step(up: Bool) {
        guard let index = detents.firstIndex(of: detent) else { return }
        let next = index + (up ? 1 : -1)
        guard detents.indices.contains(next) else { return }
        setDetent(detents[next], animated: true)
    }

    private func height(for detent: Detent) -> CGFloat {
        let container = superview?.bounds.height ?? 800
        return switch detent {
        case .compact: compactHeight
        case .medium: max(compactHeight, container * 0.5)
        case .tall: container
        }
    }

    private func applyHeight(animated: Bool) {
        heightConstraint.constant = height(for: detent)
        guard animated, window != nil else { return superview?.setNeedsLayout() ?? () }
        UIView.animate(springDuration: 0.4, bounce: 0.1, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.superview?.layoutIfNeeded()
        }
    }

    private func applyBackground() {
        let solid = detent == .tall
        glass.isHidden = solid
        backgroundColor = solid ? .pageBackground : .clear
        clipsToBounds = solid
    }

    @objc private func drag(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: superview).y
        switch pan.state {
        case .began:
            startHeight = bounds.height
            dragsDrawer = nil
        case .changed:
            if dragsDrawer == nil {
                let scrolled = scrollView.map { $0.contentOffset.y > -$0.adjustedContentInset.top + 1 } ?? false
                dragsDrawer = !(detent == .tall && scrollView?.isTracking == true && (translation < 0 || scrolled))
            }
            guard dragsDrawer == true else { return }
            scrollView.map { $0.contentOffset.y = -$0.adjustedContentInset.top }
            let lowest = height(for: detents.first ?? .compact)
            let highest = height(for: detents.last ?? .tall)
            var proposed = startHeight - translation
            if proposed < lowest { proposed = lowest - (lowest - proposed) * 0.3 }
            if proposed > highest { proposed = highest + (proposed - highest) * 0.3 }
            heightConstraint.constant = proposed
        case .ended, .cancelled, .failed:
            guard dragsDrawer == true else { return }
            let projected = bounds.height - pan.velocity(in: superview).y * 0.15
            let target = detents.min { abs(height(for: $0) - projected) < abs(height(for: $1) - projected) } ?? detent
            if target == detent { applyHeight(animated: true) } else { setDetent(target, animated: true) }
        default: break
        }
    }
}

extension PlaceDrawerView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other == scrollView?.panGestureRecognizer
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: self)
        return abs(velocity.y) > abs(velocity.x)
    }
}

private final class DrawerHandle: UIView {
    weak var drawer: PlaceDrawerView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = String(localized: "Sheet Grabber")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func accessibilityIncrement() { drawer?.step(up: true) }
    override func accessibilityDecrement() { drawer?.step(up: false) }
}
