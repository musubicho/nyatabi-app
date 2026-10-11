import UIKit

extension MediaViewerController: UIGestureRecognizerDelegate {
    func configureDismiss() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer, let page = currentImagePage, page.zoomScale <= 1.01 else { return false }
        let velocity = pan.velocity(in: view)
        return velocity.y > abs(velocity.x)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        guard let page = currentImagePage else { return }
        let translation = pan.translation(in: view)
        let height = view.bounds.height
        switch pan.state {
        case .began:
            setChrome(visible: false, animated: true)
        case .changed:
            let shrink = 1 - min(0.35, max(0, translation.y) / height * 0.6)
            page.photo.transform = CGAffineTransform(translationX: translation.x, y: translation.y).scaledBy(x: shrink, y: shrink)
            backdrop.alpha = MediaDismiss.backgroundAlpha(translation: translation.y, height: height)
        case .ended, .cancelled:
            if pan.state == .ended, MediaDismiss.shouldFinish(translation: translation.y, velocity: pan.velocity(in: view).y, height: height) {
                animateOut()
            } else {
                UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0) {
                    page.photo.transform = .identity
                    self.backdrop.alpha = 1
                }
                setChrome(visible: chromeVisible, animated: true)
            }
        default:
            break
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !didAnimateIn else { return }
        view.layoutIfNeeded()
        guard let item = currentItem, let page = currentImagePage, let source = sourceView?(item), source.window != nil,
              !UIAccessibility.isReduceMotionEnabled else { return fadeIn() }
        let target = page.photo.convert(page.photo.bounds, to: view)
        let ghost = ghostView(image: page.photo.image, frame: source.convert(source.bounds, to: view), radius: source.layer.cornerRadius)
        page.photo.isHidden = true
        backdrop.alpha = 0
        setChrome(visible: false, animated: false)
        view.addSubview(ghost)
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0) {
            ghost.frame = target
            ghost.layer.cornerRadius = 0
            self.backdrop.alpha = 1
        } completion: { _ in
            page.photo.isHidden = false
            ghost.removeFromSuperview()
            self.setChrome(visible: true, animated: true)
        }
    }

    func animateOut(then completion: (() -> Void)? = nil) {
        let finish = { [weak self] in
            guard let self else { return }
            if let onClose { onClose() } else { dismiss(animated: false) }
            completion?()
        }
        guard !UIAccessibility.isReduceMotionEnabled, let page = currentImagePage, let image = page.photo.image else {
            return UIView.animate(withDuration: 0.2, animations: { self.view.alpha = 0 }, completion: { _ in finish() })
        }
        let ghost = ghostView(image: image, frame: page.convert(page.photo.frame, to: view), radius: 0)
        page.photo.isHidden = true
        view.addSubview(ghost)
        setChrome(visible: false, animated: true)
        let source = currentItem.flatMap { sourceView?($0) }.flatMap { view -> UIView? in view.window != nil ? view : nil }
        UIView.animate(withDuration: 0.32, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0) {
            if let source {
                ghost.frame = source.convert(source.bounds, to: self.view)
                ghost.layer.cornerRadius = source.layer.cornerRadius
            } else {
                ghost.alpha = 0
                ghost.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            }
            self.backdrop.alpha = 0
        } completion: { _ in finish() }
    }

    private func fadeIn() {
        guard presentingViewController != nil else { return }
        view.alpha = 0
        UIView.animate(withDuration: 0.2) { self.view.alpha = 1 }
    }

    private func ghostView(image: UIImage?, frame: CGRect, radius: CGFloat) -> UIImageView {
        let ghost = UIImageView(image: image)
        ghost.contentMode = .scaleAspectFill
        ghost.clipsToBounds = true
        ghost.layer.cornerRadius = radius
        ghost.layer.cornerCurve = .continuous
        ghost.frame = frame
        return ghost
    }
}
