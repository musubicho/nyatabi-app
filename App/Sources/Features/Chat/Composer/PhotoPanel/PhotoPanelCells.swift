import AVFoundation
import UIKit

enum PhotoPanelMetrics {
    static let inset: CGFloat = Spacing.m
    static let gap: CGFloat = 3
    static let cellRadius: CGFloat = 6
    static let topRadius: CGFloat = 20
    static let heightFraction: CGFloat = 0.6
    static let maxWidth: CGFloat = 560
    // In dark mode the page color is the screen color, so the panel lifts itself with the card color.
    static let panelColor = UIColor { $0.userInterfaceStyle == .dark ? .cardBackground : .pageBackground }
    static let tileColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.08) : .cardBackground }
}

final class PhotoPanelPhotoCell: UICollectionViewCell {
    static let reuseId = "photo"
    let imageView = UIImageView()
    var representedId: String?
    private let badge = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .cardBackground
        imageView.layer.cornerRadius = PhotoPanelMetrics.cellRadius
        imageView.layer.cornerCurve = .continuous
        badge.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        badge.textAlignment = .center
        badge.textColor = .onAccent
        badge.layer.cornerRadius = 11
        badge.layer.borderWidth = 1.5
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.shadowColor = UIColor.black.cgColor
        badge.layer.shadowRadius = 2
        badge.layer.shadowOffset = .zero
        badge.isAccessibilityElement = false
        for view in [imageView, badge] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            badge.widthAnchor.constraint(equalToConstant: 22),
            badge.heightAnchor.constraint(equalToConstant: 22),
            badge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -5),
            badge.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
        ])
        isAccessibilityElement = true
        accessibilityTraits = [.image, .button]
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: PhotoPanelPhotoCell, _: UITraitCollection) in
            cell.imageView.layer.borderColor = UIColor.accent.resolvedColor(with: cell.traitCollection).cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageView.image = nil
        representedId = nil
    }

    func mark(order: Int?) {
        let picked = order != nil
        badge.text = order.map { $0.formatted() }
        badge.backgroundColor = picked ? .accent : .clear
        badge.layer.borderWidth = picked ? 0 : 1.5
        badge.layer.shadowOpacity = picked ? 0 : 0.3
        badge.clipsToBounds = picked
        imageView.layer.borderWidth = picked ? 2 : 0
        imageView.layer.borderColor = UIColor.accent.resolvedColor(with: traitCollection).cgColor
        accessibilityValue = order.map { String(localized: "Selected, \($0)") }
    }
}

final class PhotoPanelCameraCell: UICollectionViewCell {
    static let reuseId = "camera"
    enum Mode: Equatable { case live, ask, off }

    private let backdrop = CAGradientLayer()
    private var preview: AVCaptureVideoPreviewLayer?
    private let glyph = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = PhotoPanelMetrics.cellRadius
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true
        backdrop.colors = [UIColor(red: 0.35, green: 0.28, blue: 0.22, alpha: 1).cgColor, UIColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 1).cgColor]
        backdrop.startPoint = CGPoint(x: 0.2, y: 0)
        backdrop.endPoint = CGPoint(x: 0.8, y: 1)
        contentView.layer.addSublayer(backdrop)
        glyph.image = MusubiIcon.glyph(for: "camera", side: 28)
        glyph.tintColor = .white
        glyph.contentMode = .center
        label.font = UIFont.appPreferredFont(forTextStyle: .caption1)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [glyph, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Spacing.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: Spacing.s),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityIdentifier = "photo-panel.camera"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = contentView.bounds
        preview?.frame = contentView.bounds
        CATransaction.commit()
    }

    func configure(_ mode: Mode, session: AVCaptureSession?) {
        if let session, preview == nil {
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            contentView.layer.insertSublayer(layer, above: backdrop)
            preview = layer
            setNeedsLayout()
        }
        preview?.isHidden = mode != .live
        switch mode {
        case .live:
            label.text = nil
            accessibilityLabel = String(localized: "Take Photo")
        case .ask:
            label.text = String(localized: "Allow Camera")
            accessibilityLabel = label.text
        case .off:
            label.text = String(localized: "Camera Off")
            accessibilityLabel = String(localized: "Camera access is off. Open Settings.")
        }
        label.isHidden = label.text == nil
    }
}

final class PhotoPanelMoreCell: UICollectionViewCell {
    static let reuseId = "more"

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = PhotoPanelMetrics.tileColor
        contentView.layer.cornerRadius = PhotoPanelMetrics.cellRadius
        contentView.layer.cornerCurve = .continuous
        let glyph = UIImageView(image: MusubiIcon.glyph(for: "plus", side: 22))
        glyph.tintColor = .accent
        let label = UILabel()
        label.text = String(localized: "Choose More Photos")
        label.font = UIFont.preferredFont(.footnote, weight: .medium)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .accent
        label.textAlignment = .center
        label.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [glyph, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Spacing.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: Spacing.s),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = label.text
        accessibilityIdentifier = "photo-panel.more"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
