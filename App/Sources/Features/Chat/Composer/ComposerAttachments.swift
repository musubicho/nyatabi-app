import LedgerDomain
import UIKit

struct ComposerAttachment {
    enum Content {
        case photo(thumbnail: UIImage, jpeg: Data, capturedAt: Date)
        case place(Candidate)
        case resolving
        case failed
    }

    let id: UUID
    var content: Content

    init(id: UUID = UUID(), content: Content) {
        self.id = id
        self.content = content
    }

    @MainActor init?(_ image: UIImage, capturedAt: Date) {
        guard let jpeg = LedgerViewController.receiptJPEG(image) else { return nil }
        let scale = 72 / max(1, min(image.size.width, image.size.height))
        let thumbnail = image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale)) ?? image
        self.init(content: .photo(thumbnail: thumbnail, jpeg: jpeg, capturedAt: capturedAt))
    }
}

@MainActor
final class ComposerPhotoPicker {
    private weak var composer: ChatComposerView?

    init(composer: ChatComposerView) {
        self.composer = composer
    }

    var actions: [UIAction] {
        let full = (composer?.attachmentCount ?? 0) >= ChatComposerView.attachmentLimit
        return [
            UIAction(title: String(localized: "Photo"), image: MusubiIcon.uiImage(for: "photo.on.rectangle"), attributes: full ? .disabled : []) { [weak self] _ in self?.pick() },
        ]
    }

    private func pick() {
        guard let composer, let presenter = composer.presenter else { return }
        let pickedAt = Date()
        let camera = CaptureCameraViewController(mode: .photo, limit: ChatComposerView.attachmentLimit - composer.attachmentCount) { [weak composer] shots in
            for shot in shots { composer?.addAttachment(shot.image, capturedAt: shot.capturedAt ?? pickedAt) }
        }
        presenter.present(camera, animated: true)
    }
}

final class ComposerAttachmentChip: UIVisualEffectView {
    let attachmentId: UUID
    private let open = UIButton(type: .system)
    private let remove = UIButton(type: .system)
    private var last: ComposerAttachment?

    init(_ attachment: ComposerAttachment, onOpen: @escaping () -> Void, onRemove: @escaping () -> Void) {
        attachmentId = attachment.id
        super.init(effect: nil)
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        effect = glass
        cornerConfiguration = .capsule()
        open.configuration = .plain()
        open.configuration?.baseForegroundColor = .label
        open.configuration?.imagePadding = 6
        open.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 0)
        open.titleLabel?.lineBreakMode = .byTruncatingTail
        open.addAction(UIAction { _ in onOpen() }, for: .primaryActionTriggered)
        remove.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)), for: .normal)
        remove.tintColor = .secondaryLabel
        remove.addAction(UIAction { _ in onRemove() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [open, remove])
        stack.alignment = .center
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            open.widthAnchor.constraint(lessThanOrEqualToConstant: 200),
            open.heightAnchor.constraint(equalTo: heightAnchor),
            remove.widthAnchor.constraint(equalToConstant: 30),
            remove.heightAnchor.constraint(equalTo: heightAnchor),
        ])
        configure(attachment)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (chip: ComposerAttachmentChip, _: UITraitCollection) in
            if let last = chip.last { chip.configure(last) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    // Drawn 32pt tall; the row is 44pt, so taps above and below still land on the chip's buttons.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, bounds.insetBy(dx: 0, dy: -6).contains(point) else { return nil }
        return super.hitTest(CGPoint(x: point.x, y: min(max(point.y, 1), bounds.height - 1)), with: event)
    }

    func configure(_ attachment: ComposerAttachment) {
        last = attachment
        let title: String
        let image: UIImage?
        var leading: CGFloat = 10
        switch attachment.content {
        case .photo(let thumbnail, _, let capturedAt):
            title = Self.title(capturedAt)
            image = Self.circleThumbnail(thumbnail, side: 24)
            leading = 4
            open.isUserInteractionEnabled = false
            remove.accessibilityLabel = String(localized: "Remove photo from \(title)")
        case .place(let place):
            title = place.name
            var pin: UIImage?
            traitCollection.performAsCurrent { pin = MusubiIcon.uiImage(for: "mappin.and.ellipse").map(HomeViewController.chipImage) }
            image = pin
            // The 48-grid pin has ~3pt of empty canvas at 20pt; 8 + 3 matches the ✕'s 10.5pt on the other side.
            leading = 8
            open.isUserInteractionEnabled = true
            remove.accessibilityLabel = String(localized: "Remove place \(title)")
        case .resolving:
            title = String(localized: "Loading place…")
            image = nil
            open.isUserInteractionEnabled = false
            remove.accessibilityLabel = String(localized: "Cancel loading place")
        case .failed:
            title = String(localized: "Couldn't load place · Retry")
            image = MusubiIcon.glyph(for: "arrow.clockwise", side: 16)
            open.isUserInteractionEnabled = true
            remove.accessibilityLabel = String(localized: "Remove failed place attachment")
        }
        var configuration = open.configuration!
        configuration.contentInsets.leading = leading
        configuration.title = title
        configuration.image = image
        configuration.showsActivityIndicator = if case .resolving = attachment.content { true } else { false }
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .footnote)
            return attributes
        }
        open.configuration = configuration
        open.accessibilityLabel = title
        open.accessibilityIdentifier = "composer.attachment.\(title)"
    }

    private static func circleThumbnail(_ image: UIImage, side: CGFloat) -> UIImage {
        let scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        return UIGraphicsImageRenderer(bounds: bounds).image { _ in
            UIBezierPath(ovalIn: bounds).addClip()
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }

    static func title(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today \(date.formatted(style))") }
        if calendar.isDate(date, inSameDayAs: yesterday) { return String(localized: "Yesterday \(date.formatted(style))") }
        style = calendar.isDate(date, equalTo: now, toGranularity: .year) ? style.month().day() : style.year().month().day()
        return date.formatted(style)
    }
}
