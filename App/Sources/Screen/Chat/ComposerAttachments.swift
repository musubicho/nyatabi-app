import ImageIO
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct ComposerAttachment {
    let id = UUID()
    let thumbnail: UIImage
    let jpeg: Data
    let capturedAt: Date

    @MainActor init?(_ image: UIImage, capturedAt: Date) {
        guard let jpeg = LedgerViewController.receiptJPEG(image) else { return nil }
        let scale = 72 / max(1, min(image.size.width, image.size.height))
        thumbnail = image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale)) ?? image
        self.jpeg = jpeg
        self.capturedAt = capturedAt
    }
}

final class ComposerPhotoPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
    private weak var composer: ChatComposerView?

    init(composer: ChatComposerView) {
        self.composer = composer
    }

    lazy var menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
        let full = (self?.composer?.attachments.count ?? 0) >= ChatComposerView.attachmentLimit
        completion([
            UIAction(title: String(localized: "Take Photo"), image: UIImage(systemName: "camera"), attributes: full ? .disabled : []) { _ in self?.pick(.camera) },
            UIAction(title: String(localized: "Photo Library"), image: UIImage(systemName: "photo.on.rectangle"), attributes: full ? .disabled : []) { _ in
                self?.pick(.library)
            },
        ])
    }])

    private var presenter: UIViewController? {
        sequence(first: composer as UIResponder?, next: { $0?.next }).lazy.compactMap { $0 as? UIViewController }.first
    }

    private func pick(_ source: ReceiptSource) {
        guard let composer, let presenter else { return }
        if source == .camera, UIImagePickerController.isSourceTypeAvailable(.camera) {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = self
            presenter.present(picker, animated: true)
        } else {
            var configuration = PHPickerConfiguration()
            configuration.filter = .images
            configuration.selection = .ordered
            configuration.selectionLimit = max(1, ChatComposerView.attachmentLimit - composer.attachments.count)
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = self
            presenter.present(picker, animated: true)
        }
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        let capturedAt = (info[.mediaMetadata] as? [String: Any]).flatMap(ReceiptPhotoMetadata.captureDate) ?? Date()
        picker.dismiss(animated: true)
        guard let image = info[.originalImage] as? UIImage else { return }
        composer?.addAttachment(image, capturedAt: capturedAt)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let pickedAt = Date()
        Task {
            var failed = false
            for result in results {
                let data = await withCheckedContinuation { continuation in
                    _ = result.itemProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        continuation.resume(returning: data)
                    }
                }
                guard let data, let image = UIImage(data: data) else { failed = true; continue }
                let metadata = CGImageSourceCreateWithData(data as CFData, nil)
                    .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [String: Any]
                composer?.addAttachment(image, capturedAt: metadata.flatMap(ReceiptPhotoMetadata.captureDate) ?? pickedAt)
            }
            guard failed else { return }
            let alert = UIAlertController(title: String(localized: "Couldn't load photos"), message: String(localized: "Some photos couldn't be loaded. Please choose them again."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            presenter?.present(alert, animated: true)
        }
    }
}

final class ComposerAttachmentChip: UIVisualEffectView {
    let attachmentId: UUID

    init(_ attachment: ComposerAttachment, onRemove: @escaping () -> Void) {
        attachmentId = attachment.id
        super.init(effect: nil)
        let glass = UIGlassEffect(style: .regular)
        glass.isInteractive = true
        effect = glass
        cornerConfiguration = .capsule()
        let thumbnail = UIImageView(image: attachment.thumbnail)
        thumbnail.contentMode = .scaleAspectFill
        thumbnail.clipsToBounds = true
        thumbnail.layer.cornerRadius = 6
        thumbnail.layer.cornerCurve = .continuous
        let label = UILabel()
        label.text = Self.title(attachment.capturedAt)
        label.font = .systemFont(ofSize: 13, weight: .regular)
        label.textColor = .label
        let remove = UIButton(type: .system)
        remove.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)), for: .normal)
        remove.tintColor = .secondaryLabel
        remove.accessibilityLabel = String(localized: "Remove photo from \(label.text ?? "")")
        remove.addAction(UIAction { _ in onRemove() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [thumbnail, label, remove])
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            thumbnail.widthAnchor.constraint(equalToConstant: 24),
            thumbnail.heightAnchor.constraint(equalToConstant: 24),
            remove.widthAnchor.constraint(equalToConstant: 30),
            remove.heightAnchor.constraint(equalTo: heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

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
