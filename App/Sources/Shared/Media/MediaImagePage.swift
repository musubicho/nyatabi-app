import UIKit

final class MediaImagePage: UIScrollView, UIScrollViewDelegate {
    enum State {
        case placeholder, loading, loaded, failed
    }

    private(set) var state = State.placeholder
    let photo = UIImageView()
    var onTap: (() -> Void)?
    var onLoaded: (() -> Void)?
    private let source: MediaImageSource
    private let ring = CAShapeLayer()
    private let track = CAShapeLayer()
    private let ringView = UIView()
    private let retry = UIButton(configuration: .glass())
    private var laidOutSize = CGSize.zero
    private var imageSize: CGSize
    private var generation = 0

    var displayedImage: UIImage? { photo.image }
    var allowsDismissPan: Bool { zoomScale <= 1.01 && contentOffset.y <= -adjustedContentInset.top + 1 }

    init(source: MediaImageSource) {
        self.source = source
        let placeholder = source.placeholder
        imageSize = source.size ?? placeholder?.size ?? CGSize(width: 1, height: 1)
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = 4
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        photo.image = placeholder
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.backgroundColor = UIColor(white: 0.12, alpha: 1)
        photo.isAccessibilityElement = true
        photo.accessibilityTraits = .image
        addSubview(photo)
        configureProgress()
        retry.configuration?.title = String(localized: "Retry")
        retry.configuration?.baseForegroundColor = .white
        retry.isHidden = true
        retry.addAction(UIAction { [weak self] _ in Task { await self?.loadFull() } }, for: .primaryActionTriggered)
        addSubview(retry)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomPhoto(_:)))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.require(toFail: doubleTap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func release() {
        guard state != .placeholder else { return }
        generation += 1
        photo.image = source.placeholder
        photo.backgroundColor = UIColor(white: 0.12, alpha: 1)
        imageSize = source.size ?? source.placeholder?.size ?? imageSize
        laidOutSize = .zero
        setState(.placeholder)
        setNeedsLayout()
    }

    func loadFull() async {
        guard state != .loading, state != .loaded else { return }
        setState(.loading)
        let started = generation
        let image = await source.load { [weak self] progress in self?.ring.strokeEnd = max(0.04, min(1, progress)) }
        guard started == generation else { return }
        guard let image else { return setState(.failed) }
        photo.image = image
        photo.backgroundColor = .clear
        imageSize = image.size
        laidOutSize = .zero
        setState(.loaded)
        setNeedsLayout()
        onLoaded?()
    }

    private func setState(_ next: State) {
        state = next
        ringView.isHidden = next != .loading
        retry.isHidden = next != .failed
        if next == .loading { ring.strokeEnd = 0.04 }
    }

    private func configureProgress() {
        let path = UIBezierPath(arcCenter: CGPoint(x: 28, y: 28), radius: 24, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        track.path = path
        track.fillColor = UIColor(white: 0, alpha: 0.25).cgColor
        track.strokeColor = UIColor(white: 1, alpha: 0.25).cgColor
        track.lineWidth = 4
        ring.path = path
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = UIColor.white.cgColor
        ring.lineWidth = 4
        ring.lineCap = .round
        ringView.layer.addSublayer(track)
        ringView.layer.addSublayer(ring)
        ringView.isHidden = true
        ringView.isUserInteractionEnabled = false
        ringView.accessibilityLabel = String(localized: "Loading")
        addSubview(ringView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if laidOutSize != bounds.size, bounds.width > 0 {
            laidOutSize = bounds.size
            zoomScale = 1
            let widthScale = bounds.width / max(imageSize.width, 1)
            // Long receipts start at full width and scroll vertically instead of shrinking to a sliver.
            let scale = imageSize.height / max(imageSize.width, 1) > 2.5 ? widthScale : min(widthScale, bounds.height / max(imageSize.height, 1))
            photo.frame = CGRect(x: 0, y: 0, width: imageSize.width * scale, height: imageSize.height * scale)
            contentSize = photo.frame.size
        }
        centerPhoto()
        let visible = CGRect(origin: contentOffset, size: bounds.size)
        ringView.frame = CGRect(x: visible.midX - 28, y: visible.midY - 28, width: 56, height: 56)
        retry.sizeToFit()
        retry.center = CGPoint(x: visible.midX, y: visible.midY)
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
