import UIKit

final class ReceiptPaperView: UIView {
    var onZoom: () -> Void = {}
    private let column = UIStackView()
    private let imageBox = UIView()
    private let shadowBox = UIView()
    private let paper = UIView()
    private let imageView = UIImageView()
    private let scanLine = UIView()
    private let zoom = UIButton(configuration: .glass())
    private let remote = ReceiptCardView(spacing: Spacing.xs)
    private let loading = UIActivityIndicatorView(style: .medium)
    private var maxHeight: NSLayoutConstraint!
    private var preferredHeight: NSLayoutConstraint!
    private var aspect: NSLayoutConstraint?
    private var scanning = false
    private var scanHeight: CGFloat = 0

    var paperFrame: CGRect { shadowBox.convert(shadowBox.bounds, to: self) }
    var zoomSource: UIView? { imageBox.isHidden ? nil : paper }

    init() {
        super.init(frame: .zero)
        column.axis = .vertical
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        shadowBox.translatesAutoresizingMaskIntoConstraints = false
        shadowBox.layer.shadowColor = UIColor.black.cgColor
        shadowBox.layer.shadowOpacity = 0.13
        shadowBox.layer.shadowRadius = 14
        shadowBox.layer.shadowOffset = CGSize(width: 0, height: 8)
        paper.clipsToBounds = true
        paper.layer.cornerRadius = 6
        paper.layer.cornerCurve = .continuous
        paper.backgroundColor = .white
        imageView.contentMode = .scaleAspectFit
        scanLine.backgroundColor = .accent
        scanLine.layer.shadowColor = UIColor.accent.cgColor
        scanLine.layer.shadowOpacity = 0.6
        scanLine.layer.shadowRadius = 6
        scanLine.layer.shadowOffset = .zero
        scanLine.isHidden = true
        var configuration = UIButton.Configuration.glass()
        configuration.image = MusubiIcon.glyph(for: "arrow.up.left.and.arrow.down.right", side: 17)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: .preferredFont(.footnote, weight: .semibold))
        configuration.cornerStyle = .capsule
        zoom.configuration = configuration
        zoom.accessibilityLabel = String(localized: "Zoom In")
        zoom.accessibilityIdentifier = "receipt-zoom"
        zoom.addAction(UIAction { [weak self] _ in self?.onZoom() }, for: .primaryActionTriggered)
        for view in [paper, imageView, zoom] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        imageBox.addSubview(shadowBox)
        shadowBox.addSubview(paper)
        paper.addSubview(imageView)
        paper.addSubview(scanLine)
        shadowBox.addSubview(zoom)
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = String(localized: "Receipt")
        maxHeight = shadowBox.heightAnchor.constraint(lessThanOrEqualToConstant: 320)
        preferredHeight = shadowBox.heightAnchor.constraint(equalToConstant: 320)
        preferredHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            shadowBox.topAnchor.constraint(equalTo: imageBox.topAnchor),
            shadowBox.bottomAnchor.constraint(equalTo: imageBox.bottomAnchor),
            shadowBox.centerXAnchor.constraint(equalTo: imageBox.centerXAnchor),
            shadowBox.widthAnchor.constraint(lessThanOrEqualTo: imageBox.widthAnchor),
            maxHeight, preferredHeight,
            paper.topAnchor.constraint(equalTo: shadowBox.topAnchor),
            paper.bottomAnchor.constraint(equalTo: shadowBox.bottomAnchor),
            paper.leadingAnchor.constraint(equalTo: shadowBox.leadingAnchor),
            paper.trailingAnchor.constraint(equalTo: shadowBox.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: paper.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: paper.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: paper.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: paper.trailingAnchor),
            zoom.topAnchor.constraint(equalTo: shadowBox.topAnchor, constant: Spacing.s),
            zoom.trailingAnchor.constraint(equalTo: shadowBox.trailingAnchor, constant: -Spacing.s),
        ])

        buildRemoteCard()

        loading.startAnimating()
        loading.heightAnchor.constraint(equalToConstant: 200).isActive = true
        for view in [imageBox, remote, loading] { column.addArrangedSubview(view) }
    }

    private func buildRemoteCard() {
        let art = UIImageView(image: UIImage(named: "state-receipt"))
        art.contentMode = .scaleAspectFit
        art.translatesAutoresizingMaskIntoConstraints = false
        art.widthAnchor.constraint(equalToConstant: 56).isActive = true
        art.heightAnchor.constraint(equalToConstant: 56).isActive = true
        let title = UILabel()
        title.text = String(localized: "The photo is on another member's device")
        title.font = .preferredFont(.subheadline, weight: .semibold)
        let detail = UILabel()
        detail.text = String(localized: "Receipt photos don't sync; the expense and split already have.")
        detail.font = .appPreferredFont(forTextStyle: .caption1)
        detail.textColor = .secondaryLabel
        for label in [title, detail] {
            label.numberOfLines = 0
            label.textAlignment = .center
        }
        remote.stack.alignment = .center
        for view in [art, title, detail] { remote.stack.addArrangedSubview(view) }
        remote.isAccessibilityElement = true
        remote.accessibilityLabel = [title.text, detail.text].compactMap { $0 }.joined(separator: ", ")
        remote.accessibilityIdentifier = "receipt-remote"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(image: UIImage?, remote isRemote: Bool, height: CGFloat, scanning: Bool) {
        imageBox.isHidden = image == nil
        remote.isHidden = image != nil || !isRemote
        loading.isHidden = image != nil || isRemote
        maxHeight.constant = height
        preferredHeight.constant = height
        if let image, imageView.image !== image {
            imageView.image = image
            aspect?.isActive = false
            aspect = shadowBox.widthAnchor.constraint(equalTo: shadowBox.heightAnchor, multiplier: image.size.width / max(image.size.height, 1))
            aspect?.isActive = true
        }
        if self.scanning != scanning {
            self.scanning = scanning
            scanLine.isHidden = !scanning
            if !scanning { scanLine.layer.removeAnimation(forKey: "scan") }
            scanHeight = 0
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shadowBox.layer.shadowPath = UIBezierPath(roundedRect: shadowBox.bounds, cornerRadius: 6).cgPath
        guard scanning, paper.bounds.height > 0 else { return }
        let height = paper.bounds.height
        scanLine.bounds = CGRect(x: 0, y: 0, width: paper.bounds.width, height: 2)
        scanLine.center = CGPoint(x: paper.bounds.midX, y: height / 2)
        guard !UIAccessibility.isReduceMotionEnabled, scanHeight != height else { return }
        scanHeight = height
        let sweep = CABasicAnimation(keyPath: "position.y")
        sweep.fromValue = Spacing.m
        sweep.toValue = height - Spacing.m
        sweep.duration = 1.6
        sweep.autoreverses = true
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.isRemovedOnCompletion = false
        scanLine.layer.add(sweep, forKey: "scan")
    }
}
