import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

extension PhotoPanelViewController: PHPickerViewControllerDelegate {
    func configureButtons() {
        back.configuration?.image = UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        back.configuration?.baseForegroundColor = .label
        back.accessibilityLabel = String(localized: "Back")
        back.accessibilityIdentifier = "photo-panel.back"
        back.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let onBack = onBack
            close { onBack?() }
        }, for: .primaryActionTriggered)

        library.configuration?.image = MusubiIcon.glyph(for: "photo.on.rectangle", side: 18)
        library.configuration?.imagePadding = 6
        library.configuration?.baseForegroundColor = .label
        library.configuration?.title = String(localized: "Photo Library")
        library.configuration?.titleTextAttributesTransformer = Self.semibold
        library.accessibilityIdentifier = "photo-panel.library"
        library.addAction(UIAction { [weak self] _ in self?.openLibrary() }, for: .primaryActionTriggered)

        add.configuration?.titleTextAttributesTransformer = Self.semibold
        add.accessibilityIdentifier = "photo-panel.add"
        add.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Task { await self.commit() }
        }, for: .primaryActionTriggered)
    }

    private static let semibold = UIConfigurationTextAttributesTransformer { attributes in
        var attributes = attributes
        attributes.font = UIFont.preferredFont(.body, weight: .semibold)
        return attributes
    }

    func updateBar() {
        let count = selection.ids.count
        library.isHidden = count > 0
        add.isHidden = count == 0
        add.configuration?.title = String(localized: "Add \(count) Photos")
        add.configuration?.showsActivityIndicator = committing
        add.isEnabled = !committing
        library.isEnabled = !selection.isFull
    }

    func commit() async {
        guard !committing, !selection.ids.isEmpty else { return }
        committing = true
        updateBar()
        let ids = selection.ids
        var picks: [PhotoPanelPick] = []
        for id in ids {
            if let shot = captured[id] {
                picks.append(PhotoPanelPick(image: shot.image, capturedAt: shot.capturedAt))
            } else if let asset = assets[id], let image = await Self.fullImage(asset) {
                picks.append(PhotoPanelPick(image: image, capturedAt: asset.creationDate))
            }
        }
        guard view.window != nil else { return }
        guard picks.count == ids.count else {
            committing = false
            updateBar()
            Toast.show(String(localized: "Couldn't load some photos. Try again."), style: .failure)
            return
        }
        // The composer scrolls its chip row to the newest chip, so the last pick is the one that can land in view.
        finish(picks, source: handoffSource(for: ids[ids.count - 1], image: picks[picks.count - 1].image))
    }

    private static func fullImage(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            options.version = .current
            // ComposerAttachment shrinks to 1600 on the long side; ask for no more than that.
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1600, height: 1600), contentMode: .aspectFit,
                                                  options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    private func handoffSource(for id: String, image: UIImage) -> (image: UIImage, frame: CGRect)? {
        guard let window = view.window, let index = items.firstIndex(where: { $0 == .asset(id) || $0 == .captured(id) }),
              let cell = grid.cellForItem(at: IndexPath(item: index, section: 0)) as? PhotoPanelPhotoCell,
              grid.bounds.intersects(cell.frame) else { return nil }
        return (cell.imageView.image ?? image, cell.imageView.convert(cell.imageView.bounds, to: window))
    }

    private func finish(_ picks: [PhotoPanelPick], source: (image: UIImage, frame: CGRect)?) {
        // Hand off while the panel slides away, so the photo flies out of the grid instead of after it is gone.
        onPick?(picks, source)
        onPick = nil
        close()
    }

    private func openLibrary() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = max(1, selection.remaining)
        configuration.selection = .ordered
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let providers = results.map(\.itemProvider)
        Task {
            picker.dismiss(animated: true)
            guard !providers.isEmpty else { return }
            committing = true
            updateBar()
            var picks: [PhotoPanelPick] = []
            for provider in providers {
                if let pick = await Self.load(provider) { picks.append(pick) }
            }
            guard !picks.isEmpty else {
                committing = false
                updateBar()
                Toast.show(String(localized: "Couldn't load some photos. Try again."), style: .failure)
                return
            }
            finish(picks, source: nil)
        }
    }

    private static func load(_ provider: NSItemProvider) async -> PhotoPanelPick? {
        let data: Data? = await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data, let image = UIImage(data: data) else { return nil }
        let metadata = CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [String: Any] }
        return PhotoPanelPick(image: image, capturedAt: metadata.flatMap(ReceiptPhotoMetadata.captureDate))
    }
}

final class PhotoPanelStatusView: UIStackView {
    var onAction: (() -> Void)?
    private let title = UILabel()
    private let body = UILabel()
    private let allow = UIButton.capsule(.primary, small: false)
    private let settings = UIButton.capsule(.tint, small: false)

    override init(frame: CGRect) {
        super.init(frame: frame)
        axis = .vertical
        alignment = .center
        spacing = Spacing.s
        title.font = UIFont.preferredFont(.headline, weight: .semibold)
        title.adjustsFontForContentSizeCategory = true
        title.textAlignment = .center
        title.numberOfLines = 0
        body.font = UIFont.appPreferredFont(forTextStyle: .subheadline)
        body.adjustsFontForContentSizeCategory = true
        body.textColor = .secondaryLabel
        body.textAlignment = .center
        body.numberOfLines = 0
        allow.configuration?.title = String(localized: "Allow Photo Access")
        settings.configuration?.title = String(localized: "Open Settings")
        for button in [allow, settings] {
            button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)
        }
        allow.accessibilityIdentifier = "photo-panel.allow-photos"
        settings.accessibilityIdentifier = "photo-panel.open-settings"
        addArrangedSubview(title)
        addArrangedSubview(body)
        addArrangedSubview(allow)
        addArrangedSubview(settings)
        setCustomSpacing(Spacing.l, after: body)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(for status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined:
            isHidden = false
            title.text = String(localized: "Pick a few recent photos for Musubi")
            body.text = String(localized: "Photos are sent only when you tap Add. The rest stay on this iPhone.")
            allow.isHidden = false
            settings.isHidden = true
        case .denied, .restricted:
            isHidden = false
            title.text = String(localized: "Photo access is off")
            body.text = String(localized: "Turn it on in Settings, or pick from Photo Library.")
            allow.isHidden = true
            settings.isHidden = false
        default:
            isHidden = true
        }
    }
}
