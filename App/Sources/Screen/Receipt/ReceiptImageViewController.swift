import UIKit

final class ReceiptImageViewController: UIViewController, UIScrollViewDelegate {
    private static let inset: CGFloat = 16
    private static let radius: CGFloat = 16

    private let image: UIImage
    private let backdrop = UIVisualEffectView()
    private let wash = UIView()
    private let scroll = UIScrollView()
    private let photo = UIImageView()
    private var close: UIButton!
    private var share: UIButton!
    private var chromeVisible = true
    private var overlayRevealed = false
    private var laidOutSize = CGSize.zero

    init(image: UIImage) {
        self.image = image
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true
        for overlay in [backdrop, wash] as [UIView] {
            overlay.isUserInteractionEnabled = false
            view.addSubview(overlay)
        }
        scroll.delegate = self
        scroll.maximumZoomScale = 4
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        view.addSubview(scroll)
        photo.image = image
        photo.contentMode = .scaleAspectFit
        photo.clipsToBounds = true
        photo.layer.cornerCurve = .continuous
        photo.isAccessibilityElement = true
        photo.accessibilityTraits = .image
        photo.accessibilityLabel = String(localized: "Receipt")
        scroll.addSubview(photo)
        close = Self.button("xmark", label: String(localized: "Close")) { [weak self] in self?.dismiss(animated: true) }
        close.accessibilityIdentifier = "receipt-image-close"
        share = Self.button("square.and.arrow.up", label: String(localized: "Share")) { [weak self] in self?.presentShare() }
        view.addSubview(close)
        view.addSubview(share)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoom(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(doubleTap)
        scroll.addGestureRecognizer(singleTap)
        applyBackdrop()
        overlayAlpha(0)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setOverlay(revealed: true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setOverlay(revealed: false, animated: animated)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        wash.frame = view.bounds
        scroll.frame = view.bounds
        let top = view.safeAreaInsets.top + Spacing.s
        let side = CGSize(width: 44, height: 44)
        close.frame = CGRect(origin: CGPoint(x: view.safeAreaInsets.left + Spacing.l, y: top), size: side)
        share.frame = CGRect(origin: CGPoint(x: view.bounds.width - view.safeAreaInsets.right - Spacing.l - side.width, y: top), size: side)
        guard laidOutSize != view.bounds.size else { return centerPhoto() }
        laidOutSize = view.bounds.size
        layoutPhoto()
    }

    override func accessibilityPerformEscape() -> Bool {
        dismiss(animated: true)
        return true
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerPhoto()
        photo.layer.cornerRadius = Self.radius / max(scroll.zoomScale, 0.01)
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        if photo.convert(photo.bounds, to: view).contains(gesture.location(in: view)) {
            chromeVisible.toggle()
            UIView.animate(withDuration: 0.18, delay: 0, options: .beginFromCurrentState) { self.chromeAlpha(1) }
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func zoom(_ gesture: UITapGestureRecognizer) {
        let animated = !UIAccessibility.isReduceMotionEnabled
        guard scroll.zoomScale <= 1.01 else { return scroll.setZoomScale(1, animated: animated) }
        let point = gesture.location(in: photo)
        let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
        scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: animated)
    }

    private func layoutPhoto() {
        scroll.zoomScale = 1
        let vertical = max(view.safeAreaInsets.top, view.safeAreaInsets.bottom) + Self.inset
        let box = CGSize(width: max(view.bounds.width - Self.inset * 2, 1), height: max(view.bounds.height - vertical * 2, 1))
        let scale = min(box.width / max(image.size.width, 1), box.height / max(image.size.height, 1))
        photo.frame = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
        photo.layer.cornerRadius = Self.radius
        scroll.contentSize = photo.frame.size
        centerPhoto()
    }

    private func centerPhoto() {
        let x = max(0, (scroll.bounds.width - photo.frame.width) / 2)
        let y = max(0, (scroll.bounds.height - photo.frame.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func setOverlay(revealed: Bool, animated: Bool) {
        overlayRevealed = revealed
        guard animated, let coordinator = transitionCoordinator else { return overlayAlpha(revealed ? 1 : 0) }
        coordinator.animate(alongsideTransition: { _ in self.overlayAlpha(revealed ? 1 : 0) }, completion: { context in
            guard context.isCancelled else { return }
            self.overlayRevealed = !revealed
            self.overlayAlpha(revealed ? 0 : 1)
        })
    }

    private func overlayAlpha(_ value: CGFloat) {
        backdrop.alpha = value
        wash.alpha = value
        chromeAlpha(value)
    }

    private func chromeAlpha(_ value: CGFloat) {
        let alpha = overlayRevealed && chromeVisible ? value : 0
        for button in [close, share] {
            button?.alpha = alpha
            button?.isUserInteractionEnabled = alpha > 0
        }
    }

    private func applyBackdrop() {
        let reduce = UIAccessibility.isReduceTransparencyEnabled
        backdrop.effect = reduce ? nil : UIBlurEffect(style: .systemThinMaterial)
        wash.backgroundColor = UIColor.black.withAlphaComponent(reduce ? 0.6 : 0.1)
    }

    private func presentShare() {
        let activity = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = share
        present(activity, animated: true)
    }

    private static func button(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.glass()
        configuration.image = MusubiIcon.assetName(for: symbol) == nil
            ? UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            : MusubiIcon.glyph(for: symbol, side: 20)
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        return button
    }
}
