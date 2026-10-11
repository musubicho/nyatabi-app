import UIKit

final class ReceiptImageViewController: UIViewController, UIScrollViewDelegate {
    private let images: [UIImage]
    private let pager = UIScrollView()
    private var pages: [ReceiptImagePage] = []
    private let counter = UILabel()
    private var close: UIButton!
    private var share: UIButton!
    private var chromeVisible = true
    private var laidOutSize = CGSize.zero
    private var index = 0
    var onClose: (() -> Void)?

    convenience init(image: UIImage) { self.init(images: [image]) }

    init(images: [UIImage], index: Int = 0) {
        self.images = images
        self.index = min(max(index, 0), max(images.count - 1, 0))
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.04, alpha: 1)
        view.accessibilityViewIsModal = true
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.delegate = self
        view.addSubview(pager)
        pages = images.map { image in
            let page = ReceiptImagePage(image: image)
            page.onTap = { [weak self] in self?.toggleChrome() }
            pager.addSubview(page)
            return page
        }
        close = Self.button("xmark", label: String(localized: "Close")) { [weak self] in self?.closeViewer() }
        close.accessibilityIdentifier = "receipt-image-close"
        share = Self.button("square.and.arrow.up", label: String(localized: "Share")) { [weak self] in self?.presentShare() }
        share.accessibilityIdentifier = "receipt-image-share"
        counter.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        counter.textColor = .secondaryLabel
        counter.textAlignment = .center
        counter.accessibilityIdentifier = "receipt-image-page"
        for item in [close!, share!, counter] { view.addSubview(item) }
        updateCounter()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaInsets
        close.frame = CGRect(x: safe.left + 16, y: safe.top + 8, width: 44, height: 44)
        share.frame = CGRect(x: view.bounds.width - safe.right - 60, y: safe.top + 8, width: 44, height: 44)
        counter.frame = CGRect(x: 0, y: view.bounds.height - safe.bottom - 32, width: view.bounds.width, height: 24)
        pager.frame = CGRect(x: 0, y: close.frame.maxY + 16, width: view.bounds.width,
                             height: max(1, counter.frame.minY - close.frame.maxY - 32))
        guard laidOutSize != pager.bounds.size else { return }
        laidOutSize = pager.bounds.size
        for (offset, page) in pages.enumerated() {
            page.frame = CGRect(x: CGFloat(offset) * pager.bounds.width, y: 0, width: pager.bounds.width, height: pager.bounds.height)
        }
        pager.contentSize = CGSize(width: pager.bounds.width * CGFloat(pages.count), height: pager.bounds.height)
        pager.contentOffset.x = CGFloat(index) * pager.bounds.width
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { updatePage() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { updatePage() }

    override func accessibilityPerformEscape() -> Bool {
        closeViewer()
        return true
    }

    private func updatePage() {
        guard pager.bounds.width > 0 else { return }
        index = min(max(Int((pager.contentOffset.x / pager.bounds.width).rounded()), 0), max(images.count - 1, 0))
        updateCounter()
    }

    private func updateCounter() {
        counter.text = "\(index + 1) / \(images.count)"
        counter.isHidden = images.count < 2
        for (offset, page) in pages.enumerated() { page.accessibilityElementsHidden = offset != index }
    }

    private func toggleChrome() {
        chromeVisible.toggle()
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.18) {
            for item in [self.close!, self.share!, self.counter] {
                item.alpha = self.chromeVisible ? 1 : 0
                item.isUserInteractionEnabled = self.chromeVisible
                item.accessibilityElementsHidden = !self.chromeVisible
            }
        }
    }

    private func closeViewer() {
        if let onClose { onClose() } else { dismiss(animated: true) }
    }

    private func presentShare() {
        guard images.indices.contains(index) else { return }
        let activity = UIActivityViewController(activityItems: [images[index]], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = share
        present(activity, animated: true)
    }

    private static func button(_ symbol: String, label: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.glass()
        configuration.image = MusubiIcon.assetName(for: symbol) == nil
            ? UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            : MusubiIcon.glyph(for: symbol, side: 18)
        configuration.baseForegroundColor = .label
        configuration.cornerStyle = .capsule
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        return button
    }
}

private final class ReceiptImagePage: UIScrollView, UIScrollViewDelegate {
    private let photo = UIImageView()
    private var laidOutSize = CGSize.zero
    var onTap: (() -> Void)?

    init(image: UIImage) {
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 4
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        photo.image = image
        photo.isAccessibilityElement = true
        photo.accessibilityLabel = String(localized: "Receipt")
        photo.accessibilityTraits = .image
        addSubview(photo)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomPhoto(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: doubleTap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        if laidOutSize != bounds.size, bounds.width > 0, let image = photo.image {
            laidOutSize = bounds.size
            zoomScale = 1
            let width = max(1, bounds.width - 32)
            // Long receipts start at readable width and scroll vertically.
            let widthScale = width / max(image.size.width, 1)
            let scale = image.size.height / max(image.size.width, 1) > 2.5
                ? widthScale : min(widthScale, bounds.height / max(image.size.height, 1))
            photo.frame = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
            contentSize = photo.frame.size
        }
        centerPhoto()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPhoto() }

    private func centerPhoto() {
        let x = max(0, (bounds.width - photo.frame.width) / 2)
        let y = max(0, (bounds.height - photo.frame.height) / 2)
        contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    @objc private func tapped() { onTap?() }

    @objc private func zoomPhoto(_ gesture: UITapGestureRecognizer) {
        let animated = !UIAccessibility.isReduceMotionEnabled
        guard zoomScale <= 1.01 else { return setZoomScale(1, animated: animated) }
        let point = gesture.location(in: photo)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: animated)
    }
}
