import UIKit

final class GroupReplySwipe: NSObject, UIGestureRecognizerDelegate {
    private static let threshold: CGFloat = 56
    private static let limit: CGFloat = 84
    private static let edgeMargin: CGFloat = 24
    private static let restingX: CGFloat = -20

    private let pan = UIPanGestureRecognizer()
    private let hint = UIView(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    private let action: (IndexPath) -> (() -> Void)?
    private weak var collectionView: UICollectionView?
    private weak var host: UIViewController?
    private var target: (content: UIView, reply: () -> Void)?
    private var armed = false

    init(in collectionView: UICollectionView, host: UIViewController, action: @escaping (IndexPath) -> (() -> Void)?) {
        self.collectionView = collectionView
        self.host = host
        self.action = action
        super.init()
        let icon = UIImageView(image: MusubiIcon.uiImage(for: "arrowshape.turn.up.left"))
        icon.frame = hint.bounds.insetBy(dx: 7, dy: 7)
        hint.addSubview(icon)
        hint.backgroundColor = .kin.withAlphaComponent(0.06)
        hint.layer.cornerRadius = 16
        hint.alpha = 0
        hint.isUserInteractionEnabled = false
        collectionView.addSubview(hint)
        pan.addTarget(self, action: #selector(panned))
        pan.delegate = self
        collectionView.addGestureRecognizer(pan)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let collectionView else { return false }
        let velocity = pan.velocity(in: collectionView)
        let point = pan.location(in: collectionView)
        let start = point.x - pan.translation(in: collectionView).x
        // Swipes from the screen edge stay with the navigation back gesture.
        guard start > Self.edgeMargin, velocity.x > 0, abs(velocity.x) > abs(velocity.y) * 1.6,
              let path = collectionView.indexPathForItem(at: point), let reply = action(path),
              let cell = collectionView.cellForItem(at: path) else { return false }
        target = (cell.contentView, reply)
        hint.center = CGPoint(x: Self.restingX, y: cell.frame.midY)
        feedback.prepare()
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        let navigation = host?.navigationController
        return other === collectionView?.panGestureRecognizer || other === navigation?.interactivePopGestureRecognizer
            || other === navigation?.interactiveContentPopGestureRecognizer
    }

    @objc private func panned() {
        guard let collectionView, let target else { return }
        switch pan.state {
        case .began, .changed:
            let shift = min(Self.limit, max(0, pan.translation(in: collectionView).x * 0.75))
            let reveal = max(0, min(1, (shift - 12) / (Self.threshold - 12)))
            target.content.transform = CGAffineTransform(translationX: shift, y: 0)
            hint.center.x = Self.restingX + shift
            hint.alpha = reveal
            hint.transform = CGAffineTransform(scaleX: 0.5 + reveal / 2, y: 0.5 + reveal / 2)
            guard armed != (shift >= Self.threshold) else { return }
            armed.toggle()
            if armed { feedback.impactOccurred() }
        default:
            if armed, pan.state == .ended { target.reply() }
            armed = false
            self.target = nil
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                target.content.transform = .identity
                self.hint.center.x = Self.restingX
                self.hint.alpha = 0
            }
        }
    }
}
