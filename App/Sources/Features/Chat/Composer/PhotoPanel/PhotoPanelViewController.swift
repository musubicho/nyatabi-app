import AVFoundation
import Photos
import PhotosUI
import UIKit

struct PhotoPanelPick {
    let image: UIImage
    let capturedAt: Date?
}

@MainActor
final class PhotoPanelViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    var onPick: (([PhotoPanelPick], (image: UIImage, frame: CGRect)?) -> Void)?
    var onBack: (() -> Void)?

    enum Item: Hashable { case camera, captured(String), asset(String), more }

    let attachmentLimit: Int
    var selection: PhotoPanelSelection
    private let scrim = UIControl()
    private let backing = UIView()
    private let panel = UIView()
    private let layout = UICollectionViewFlowLayout()
    lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let fade = CAGradientLayer()
    private let fadeView = UIView()
    let back = UIButton(configuration: .glass())
    let library = UIButton(configuration: .glass())
    let add = UIButton(configuration: .prominentGlass())
    let status = PhotoPanelStatusView()
    let feed = CameraFeed()
    private var feedRunning = false
    var assets: [String: PHAsset] = [:]
    var captured: [String: CapturedPhoto] = [:]
    private(set) var items: [Item] = []
    private let images = PHCachingImageManager()
    private var shown = false
    var committing = false

    init(limit: Int, attachmentLimit: Int) {
        selection = PhotoPanelSelection(limit: limit)
        self.attachmentLimit = attachmentLimit
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true
        scrim.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        scrim.accessibilityLabel = String(localized: "Close")
        scrim.addAction(UIAction { [weak self] _ in self?.close() }, for: .touchUpInside)

        let corners = UICornerConfiguration.corners(topLeftRadius: .fixed(PhotoPanelMetrics.topRadius), topRightRadius: .fixed(PhotoPanelMetrics.topRadius),
                                                    bottomLeftRadius: .containerConcentric(minimum: PhotoPanelMetrics.topRadius),
                                                    bottomRightRadius: .containerConcentric(minimum: PhotoPanelMetrics.topRadius))
        backing.backgroundColor = PhotoPanelMetrics.panelColor
        backing.cornerConfiguration = corners
        backing.layer.shadowColor = UIColor.black.cgColor
        backing.layer.shadowOpacity = 0.22
        backing.layer.shadowRadius = 24
        backing.layer.shadowOffset = CGSize(width: 0, height: 8)
        panel.backgroundColor = PhotoPanelMetrics.panelColor
        panel.cornerConfiguration = corners
        panel.clipsToBounds = true
        panel.accessibilityIdentifier = "photo-panel"

        layout.minimumLineSpacing = PhotoPanelMetrics.gap
        layout.minimumInteritemSpacing = PhotoPanelMetrics.gap
        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.alwaysBounceVertical = true
        grid.contentInsetAdjustmentBehavior = .never
        grid.register(PhotoPanelPhotoCell.self, forCellWithReuseIdentifier: PhotoPanelPhotoCell.reuseId)
        grid.register(PhotoPanelCameraCell.self, forCellWithReuseIdentifier: PhotoPanelCameraCell.reuseId)
        grid.register(PhotoPanelMoreCell.self, forCellWithReuseIdentifier: PhotoPanelMoreCell.reuseId)
        grid.accessibilityIdentifier = "photo-panel.grid"

        fadeView.isUserInteractionEnabled = false
        fadeView.layer.addSublayer(fade)
        configureButtons()
        status.onAction = { [weak self] in self?.statusAction() }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (panel: PhotoPanelViewController, _: UITraitCollection) in
            panel.view.setNeedsLayout()
        }

        layoutPanel()
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appResigned), name: UIApplication.willResignActiveNotification, object: nil)
        reload()
    }

    private func layoutPanel() {
        view.addSubview(scrim)
        view.addSubview(backing)
        view.addSubview(panel)
        for subview in [grid, status, fadeView, back, library, add] { panel.addSubview(subview) }
        for subview in [scrim, backing, panel, grid, status, fadeView, back, library, add] { subview.translatesAutoresizingMaskIntoConstraints = false }
        let inset = PhotoPanelMetrics.inset
        let width = panel.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -inset * 2)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrim.topAnchor.constraint(equalTo: view.topAnchor),
            scrim.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrim.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            width,
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: PhotoPanelMetrics.maxWidth),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -inset),
            panel.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: PhotoPanelMetrics.heightFraction),
            backing.topAnchor.constraint(equalTo: panel.topAnchor),
            backing.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            backing.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            backing.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            grid.topAnchor.constraint(equalTo: panel.topAnchor, constant: inset),
            grid.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: inset),
            grid.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -inset),
            grid.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            fadeView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            fadeView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            fadeView.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            fadeView.heightAnchor.constraint(equalToConstant: 96),
            back.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: Spacing.l),
            back.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -Spacing.l),
            back.widthAnchor.constraint(equalToConstant: 44),
            back.heightAnchor.constraint(equalToConstant: 44),
            library.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -Spacing.l),
            library.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            library.heightAnchor.constraint(equalToConstant: 44),
            add.trailingAnchor.constraint(equalTo: library.trailingAnchor),
            add.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            add.heightAnchor.constraint(equalToConstant: 44),
            status.centerXAnchor.constraint(equalTo: panel.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: panel.centerYAnchor, constant: Spacing.xl),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: panel.leadingAnchor, constant: Spacing.xl),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let side = ((grid.bounds.width - PhotoPanelMetrics.gap * 2) / 3).rounded(.down)
        if layout.itemSize.width != side, side > 0 {
            layout.itemSize = CGSize(width: side, height: side)
        }
        grid.contentInset.bottom = 44 + Spacing.l * 2
        grid.verticalScrollIndicatorInsets.bottom = grid.contentInset.bottom
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = fadeView.bounds
        let base = PhotoPanelMetrics.panelColor.resolvedColor(with: traitCollection)
        fade.colors = [base.withAlphaComponent(0).cgColor, base.withAlphaComponent(0.92).cgColor]
        fade.locations = [0, 0.6]
        CATransaction.commit()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard !shown else { return }
        view.layoutIfNeeded()
        scrim.alpha = 0
        let offset = panel.bounds.height + PhotoPanelMetrics.inset + 40
        panel.transform = CGAffineTransform(translationX: 0, y: offset)
        backing.transform = panel.transform
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        startCameraIfAllowed()
        guard !shown else { return }
        shown = true
        let motion = !UIAccessibility.isReduceMotionEnabled
        UIView.animate(springDuration: motion ? 0.5 : 0.2, bounce: motion ? 0.12 : 0) {
            scrim.alpha = 1
            panel.transform = .identity
            backing.transform = .identity
        }
        UIAccessibility.post(notification: .screenChanged, argument: grid)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopCamera()
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    func close(then completion: (() -> Void)? = nil) {
        stopCamera()
        view.isUserInteractionEnabled = false
        let offset = panel.bounds.height + PhotoPanelMetrics.inset + 40
        UIView.animate(springDuration: UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.35, bounce: 0) {
            scrim.alpha = 0
            panel.transform = CGAffineTransform(translationX: 0, y: offset)
            backing.transform = panel.transform
        } completion: { _ in
            self.dismiss(animated: false, completion: completion)
        }
    }

    func reload() {
        let auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        var ids: [String] = []
        assets = [:]
        if auth == .authorized || auth == .limited {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            options.fetchLimit = 60
            PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
                ids.append(asset.localIdentifier)
                self.assets[asset.localIdentifier] = asset
            }
        }
        let shots = capturedOrder
        items = [.camera] + shots.map(Item.captured) + ids.map(Item.asset) + (auth == .limited ? [.more] : [])
        selection.retain(Set(shots + ids))
        status.show(for: auth)
        grid.reloadData()
        updateBar()
    }

    private var capturedOrder: [String] = []

    private func statusAction() {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined:
            Task {
                _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                reload()
            }
        default:
            openSettings()
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    @objc private func appBecameActive() {
        reload()
        startCameraIfAllowed()
    }

    @objc private func appResigned() {
        stopCamera()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch items[indexPath.item] {
        case .camera:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: PhotoPanelCameraCell.reuseId, for: indexPath)
            (cell as? PhotoPanelCameraCell)?.configure(cameraMode, session: cameraMode == .live && hasCamera ? feed.session : nil)
            return cell
        case .more:
            return collectionView.dequeueReusableCell(withReuseIdentifier: PhotoPanelMoreCell.reuseId, for: indexPath)
        case .captured(let id):
            let cell = photoCell(collectionView, indexPath, id: id)
            cell.imageView.image = captured[id]?.image
            cell.accessibilityLabel = String(localized: "Photo you just took")
            return cell
        case .asset(let id):
            let cell = photoCell(collectionView, indexPath, id: id)
            guard let asset = assets[id] else { return cell }
            cell.accessibilityLabel = asset.creationDate.map { ComposerAttachmentChip.title($0) } ?? String(localized: "Photo")
            let scale = view.window?.screen.scale ?? 3
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = true
            let size = CGSize(width: layout.itemSize.width * scale, height: layout.itemSize.height * scale)
            images.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { [weak cell] image, _ in
                MainActor.assumeIsolated {
                    guard let cell, cell.representedId == id else { return }
                    cell.imageView.image = image
                }
            }
            return cell
        }
    }

    private func photoCell(_ collectionView: UICollectionView, _ indexPath: IndexPath, id: String) -> PhotoPanelPhotoCell {
        let dequeued = collectionView.dequeueReusableCell(withReuseIdentifier: PhotoPanelPhotoCell.reuseId, for: indexPath)
        let cell = dequeued as? PhotoPanelPhotoCell ?? PhotoPanelPhotoCell()
        cell.representedId = id
        cell.accessibilityIdentifier = "photo-panel.photo.\(indexPath.item)"
        cell.mark(order: selection.order(of: id))
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard !committing else { return }
        switch items[indexPath.item] {
        case .camera: cameraTapped()
        case .more: PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        case .captured(let id), .asset(let id): toggle(id)
        }
    }

    private func toggle(_ id: String) {
        guard selection.toggle(id) else { return showFull() }
        UISelectionFeedbackGenerator().selectionChanged()
        refreshMarks()
        updateBar()
    }

    private func showFull() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        Toast.show(String(localized: "You can attach up to \(attachmentLimit) items."), style: .failure)
    }

    private func refreshMarks() {
        for case let cell as PhotoPanelPhotoCell in grid.visibleCells {
            cell.mark(order: cell.representedId.flatMap(selection.order))
        }
    }

    private var hasCamera: Bool { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil }

    private var cameraMode: PhotoPanelCameraCell.Mode {
        guard hasCamera else { return .live }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .live
        case .notDetermined: return .ask
        default: return .off
        }
    }

    private func reloadCameraCell() {
        guard let index = items.firstIndex(of: .camera) else { return }
        grid.reloadItems(at: [IndexPath(item: index, section: 0)])
    }

    private func startCameraIfAllowed() {
        guard shown || isBeingPresented || view.window != nil, presentedViewController == nil, !feedRunning,
              hasCamera, AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              UIApplication.shared.applicationState == .active else { return }
        feedRunning = true
        Task { _ = await feed.start() }
    }

    private func stopCamera() {
        guard feedRunning else { return }
        feedRunning = false
        feed.stop()
    }

    private func cameraTapped() {
        switch cameraMode {
        case .ask:
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                reloadCameraCell()
                startCameraIfAllowed()
            }
        case .off:
            openSettings()
        case .live:
            guard !selection.isFull else { return showFull() }
            stopCamera()
            let pickedAt = Date()
            let camera = CaptureCameraViewController(mode: .photo, limit: selection.remaining) { [weak self] shots in
                self?.addShots(shots, takenAt: pickedAt)
            }
            present(camera, animated: true)
        }
    }

    private func addShots(_ shots: [CapturedPhoto], takenAt: Date) {
        var ids: [String] = []
        for shot in shots {
            let id = "captured-" + UUID().uuidString
            captured[id] = CapturedPhoto(image: shot.image, original: nil, capturedAt: shot.capturedAt ?? takenAt, location: nil)
            ids.append(id)
        }
        capturedOrder = ids.reversed() + capturedOrder
        for id in ids { selection.toggle(id) }
        reload()
        grid.setContentOffset(.zero, animated: false)
    }
}
