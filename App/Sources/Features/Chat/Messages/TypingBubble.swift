import SwiftUI
import UIKit

final class TypingBubbleView: UIView {
    static let size = CGSize(width: 59, height: 33)
    private let dotsView = UIView(frame: CGRect(origin: .zero, size: size))
    private let dots = (0..<3).map { _ in CALayer() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .cardBackground
        layer.cornerRadius = Self.size.height / 2
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        clipsToBounds = true
        dotsView.isUserInteractionEnabled = false
        addSubview(dotsView)
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: 14 + CGFloat(index) * 12, y: 13, width: 7, height: 7)
            dot.cornerRadius = 3.5
            dotsView.layer.addSublayer(dot)
        }
        updateColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateColors() }
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Typing")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: CGSize { Self.size }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { animateDots() }
    }

    private func updateColors() {
        layer.borderColor = ChatCardView.borderColor(traitCollection)
        dots.forEach { $0.backgroundColor = UIColor.secondaryLabel.resolvedColor(with: traitCollection).cgColor }
    }

    private func animateDots() {
        guard !UIAccessibility.isReduceMotionEnabled else {
            dots.forEach { $0.removeAllAnimations(); $0.opacity = 0.5 }
            return
        }
        let period = 1.2
        let steps = 12
        let lifts = (0...steps).map { sin(Double($0) / Double(steps) * .pi) } + [0]
        let times = (0...steps).map { NSNumber(value: 0.25 * Double($0) / Double(steps)) } + [1]
        for (index, dot) in dots.enumerated() {
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            opacity.values = lifts.map { 0.25 + 0.75 * $0 }
            opacity.keyTimes = times
            let lift = CAKeyframeAnimation(keyPath: "transform.translation.y")
            lift.values = lifts.map { -3 * $0 }
            lift.keyTimes = times
            let group = CAAnimationGroup()
            group.animations = [opacity, lift]
            group.duration = period
            group.repeatCount = .infinity
            // Phase comes from the clock, so the morph's copy of the bubble bounces in step with the one it covers.
            group.timeOffset = (CACurrentMediaTime() - 0.15 * Double(index)).truncatingRemainder(dividingBy: period)
            dot.opacity = 0.25
            dot.add(group, forKey: "lift")
        }
    }

    static func morph(from start: CGRect, into cell: UICollectionViewCell, in container: UIView, alongside: @escaping () -> Void) {
        guard let card = cell.firstSubview(of: ChatCardView.self) else { return alongside() }
        let shell = TypingBubbleView(frame: start)
        shell.layer.zPosition = 1
        container.addSubview(shell)
        // The draft cell swaps its content view when the first frame arrives, so hide the whole content, not one card.
        cell.contentView.alpha = 0
        UIView.animate(withDuration: 0.15) { shell.dotsView.alpha = 0 }
        UIView.animate(springDuration: 0.45, bounce: 0, options: [.allowUserInteraction]) {
            shell.frame = card.convert(card.bounds, to: container)
            shell.layer.cornerRadius = Spacing.radius
            alongside()
        } completion: { _ in
            cell.contentView.alpha = 1
            let current = cell.window == nil ? nil : cell.firstSubview(of: ChatCardView.self)
            UIView.animate(withDuration: 0.2) {
                if let current { shell.frame = current.convert(current.bounds, to: container) }
                shell.alpha = 0
            } completion: { _ in
                shell.removeFromSuperview()
            }
        }
    }
}

struct TypingBubbleConfiguration: UIContentConfiguration {
    func makeContentView() -> UIView & UIContentView { TypingBubbleContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> TypingBubbleConfiguration { self }
}

private final class TypingBubbleContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration

    init(configuration: UIContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preservesSuperviewLayoutMargins = true
        let bubble = TypingBubbleView()
        bubble.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bubble)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: topAnchor, constant: Spacing.s),
            bubble.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Spacing.s),
            bubble.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

struct TypingBubble: UIViewRepresentable {
    func makeUIView(context: Context) -> TypingBubbleView { TypingBubbleView() }
    func updateUIView(_ uiView: TypingBubbleView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TypingBubbleView, context: Context) -> CGSize? { TypingBubbleView.size }
}
