import AVFoundation
import ImageIO
import PhotosUI
import UIKit
import UniformTypeIdentifiers

final class CaptureCameraViewController: UIViewController, PHPickerViewControllerDelegate {
    enum Mode { case receipt, photo }

    private let mode: Mode
    private let onFinish: ([CapturedPhoto]) -> Void
    private var roll: CaptureRoll
    private let feed = CameraFeed()
    private let preview: AVCaptureVideoPreviewLayer
    private let finder = UIView()
    private let bar = UIView()
    private let hint = UILabel()
    private let close = UIButton(configuration: .glass())
    private let flash = UIButton(configuration: .glass())
    private let album = UIButton(configuration: .plain())
    private let shutter = UIButton(type: .custom)
    private let shutterCore = UIView()
    private let done = UIButton(configuration: .prominentGlass())
    private let captureLocation: ReceiptCaptureLocation?
    private var state: CameraFeed.State?
    private var flashOn = false
    private var capturing = false
    private let sample: Sample?

    struct Sample {
        let state: CameraFeed.State
        let shot: () -> CapturedPhoto
    }

    init(mode: Mode, limit: Int, sample: Sample? = nil, onFinish: @escaping ([CapturedPhoto]) -> Void) {
        #if DEBUG
        let sample = sample ?? PromoMedia.cameraSample
        #endif
        self.sample = sample
        self.mode = mode
        self.onFinish = onFinish
        roll = CaptureRoll(limit: limit)
        preview = AVCaptureVideoPreviewLayer(session: feed.session)
        captureLocation = mode == .receipt && sample == nil ? ReceiptCaptureLocation() : nil
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var prefersStatusBarHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        finder.layer.addSublayer(preview)
        finder.clipsToBounds = true
        bar.backgroundColor = .black

        close.configuration?.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        close.accessibilityLabel = String(localized: "Close")
        close.accessibilityIdentifier = "capture.close"
        close.addAction(UIAction { [weak self] _ in self?.leave([]) }, for: .primaryActionTriggered)

        flash.accessibilityLabel = String(localized: "Flash")
        flash.isHidden = true
        flash.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            flashOn.toggle()
            refresh()
        }, for: .primaryActionTriggered)

        hint.font = .appPreferredFont(forTextStyle: .footnote)
        hint.adjustsFontForContentSizeCategory = true
        hint.textColor = UIColor.white.withAlphaComponent(0.82)
        hint.textAlignment = .center
        hint.numberOfLines = 2

        album.configuration?.image = MusubiIcon.glyph(for: "photo.on.rectangle", side: 26)
        album.configuration?.imagePlacement = .top
        album.configuration?.imagePadding = 6
        album.configuration?.baseForegroundColor = .white
        album.configuration?.attributedTitle = AttributedString(String(localized: "Photo Library"), attributes: AttributeContainer([.font: UIFont.appPreferredFont(forTextStyle: .footnote)]))
        album.accessibilityIdentifier = "capture.album"
        album.addAction(UIAction { [weak self] _ in self?.openAlbum() }, for: .primaryActionTriggered)

        shutter.layer.borderColor = UIColor.white.cgColor
        shutter.layer.borderWidth = 4
        shutter.layer.cornerRadius = 38
        shutterCore.backgroundColor = .white
        shutterCore.layer.cornerRadius = 30
        shutterCore.isUserInteractionEnabled = false
        shutter.addSubview(shutterCore)
        shutter.accessibilityLabel = mode == .receipt ? String(localized: "Capture Receipt Page") : String(localized: "Take Photo")
        shutter.accessibilityIdentifier = "capture.shutter"
        shutter.addAction(UIAction { [weak self] _ in self?.shoot() }, for: .primaryActionTriggered)

        done.accessibilityIdentifier = "capture.done"
        done.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            leave(roll.shots)
        }, for: .primaryActionTriggered)

        layoutControls()
        refresh()
        captureLocation?.start()
        if let sample {
            state = sample.state
            return refresh()
        }
        Task { [weak self, feed] in
            let state = await feed.start()
            guard let self else { return feed.stop() }
            self.state = state
            if let connection = preview.connection, connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            refresh()
        }
    }

    private func layoutControls() {
        for subview in [finder, bar, close, flash] { view.addSubview(subview) }
        for subview in [hint, album, shutter, done] { bar.addSubview(subview) }
        for subview in [finder, bar, close, flash, hint, album, shutter, shutterCore, done] { subview.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            finder.topAnchor.constraint(equalTo: view.topAnchor),
            finder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            finder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            finder.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -168),
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.s),
            close.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l),
            close.widthAnchor.constraint(equalToConstant: 44),
            close.heightAnchor.constraint(equalToConstant: 44),
            flash.topAnchor.constraint(equalTo: close.topAnchor),
            flash.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            flash.widthAnchor.constraint(equalToConstant: 44),
            flash.heightAnchor.constraint(equalToConstant: 44),
            hint.topAnchor.constraint(equalTo: bar.topAnchor, constant: Spacing.m),
            hint.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Spacing.xl),
            hint.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -Spacing.xl),
            shutter.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            shutter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.xl),
            shutter.widthAnchor.constraint(equalToConstant: 76),
            shutter.heightAnchor.constraint(equalToConstant: 76),
            shutterCore.centerXAnchor.constraint(equalTo: shutter.centerXAnchor),
            shutterCore.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
            shutterCore.widthAnchor.constraint(equalToConstant: 60),
            shutterCore.heightAnchor.constraint(equalToConstant: 60),
            album.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
            album.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Spacing.l),
            album.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            done.centerYAnchor.constraint(equalTo: shutter.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -Spacing.xl),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview.frame = finder.bounds
    }

    private var isReady: Bool { if case .ready = state { true } else { false } }

    private func refresh() {
        if case .ready(let hasFlash) = state { flash.isHidden = !hasFlash }
        flash.configuration?.image = UIImage(systemName: flashOn ? "bolt.fill" : "bolt.slash.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        flash.configuration?.baseForegroundColor = flashOn ? .systemYellow : .white
        flash.accessibilityValue = flashOn ? String(localized: "On") : String(localized: "Off")
        shutter.isEnabled = isReady && !roll.isFull && !capturing
        shutter.alpha = isReady ? 1 : 0.35
        album.isEnabled = !roll.isFull
        done.isHidden = roll.shots.isEmpty
        done.configuration?.title = String(localized: "Done · \(roll.shots.count)")
        switch state {
        case .denied: hint.text = String(localized: "Allow camera access in Settings to take photos, or choose from Photos.")
        case .unavailable: hint.text = String(localized: "The camera isn't available. Choose from Photos instead.")
        case .ready, nil:
            guard mode == .receipt else { return hint.text = nil }
            hint.text = roll.shots.isEmpty
                ? String(localized: "Point at the receipt. A long one can span up to \(roll.limit) pages.")
                : String(localized: "Page \(roll.shots.count + 1) of up to \(roll.limit)")
        }
    }

    private func shoot() {
        guard isReady, !capturing, !roll.isFull else { return }
        if let sample {
            roll.add([sample.shot()])
            return roll.isFull ? leave(roll.shots) : refresh()
        }
        capturing = true
        refresh()
        UIView.animate(withDuration: 0.1, animations: { self.shutterCore.transform = CGAffineTransform(scaleX: 0.86, y: 0.86) }) { _ in
            UIView.animate(withDuration: 0.16) { self.shutterCore.transform = .identity }
        }
        feed.capture(flash: flashOn) { [weak self] data, capturedAt in
            guard let self else { return }
            capturing = false
            guard let data, let image = UIImage(data: data) else {
                Toast.show(String(localized: "Couldn't take the photo. Try again."), style: .failure)
                return refresh()
            }
            let takenAt = capturedAt ?? Date()
            roll.add([CapturedPhoto(image: image, original: data, capturedAt: takenAt, location: captureLocation?.location(at: takenAt))])
            if roll.isFull { leave(roll.shots) } else { refresh() }
        }
    }

    private func openAlbum() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selection = .ordered
        configuration.selectionLimit = roll.remaining
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true) { [weak self] in self?.load(results) }
    }

    private func load(_ results: [PHPickerResult]) {
        guard !results.isEmpty else { return }
        Task {
            var picked: [CapturedPhoto] = []
            for result in results {
                let data = await withCheckedContinuation { continuation in
                    _ = result.itemProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        continuation.resume(returning: data)
                    }
                }
                guard let data, let image = UIImage(data: data) else { continue }
                let metadata = CGImageSourceCreateWithData(data as CFData, nil)
                    .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [String: Any]
                picked.append(CapturedPhoto(image: image, original: data, capturedAt: metadata.flatMap(ReceiptPhotoMetadata.captureDate)))
            }
            guard picked.count == results.count else {
                let alert = UIAlertController(title: String(localized: "Couldn't load photos"), message: String(localized: "Some photos couldn't be loaded. Please choose them again."), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                return present(alert, animated: true)
            }
            roll.add(picked)
            leave(roll.shots)
        }
    }

    private func leave(_ shots: [CapturedPhoto]) {
        feed.stop()
        captureLocation?.stop()
        let onFinish = onFinish
        dismiss(animated: true) { if !shots.isEmpty { onFinish(shots) } }
    }
}
