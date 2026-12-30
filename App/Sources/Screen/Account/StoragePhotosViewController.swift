import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

final class StoragePhotosViewController: UIViewController, UICollectionViewDelegate {
    enum Kind { case local, group, receipts }

    enum Source: Hashable, Sendable {
        case stored(EntityID)
        case group(ledgerId: EntityID, sha256: String, thumb: String?)
    }

    private struct Item: Sendable {
        let id: Source
        let byteCount: Int64
    }

    private struct Group: Sendable {
        let id: String
        let title: String
        let items: [Item]
        var byteCount: Int64 { items.reduce(0) { $0 + $1.byteCount } }
    }

    private static let noteKind = "storage-photos-note"
    private static let thumbnailSize = CGSize(width: 240, height: 240)

    private let kind: Kind
    private var groups: [Group] = []
    private var loaded = false
    private var isDeleting = false
    private var error: String?
    private let thumbnails = NSCache<NSString, UIImage>()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: Self.layout())
    private lazy var dataSource = makeDataSource()
    private let bar = CapsuleBar()
    private let barLabel = UILabel()
    private let deleteButton = UIButton.capsule(.tint, small: false)

    init(kind: Kind) {
        self.kind = kind
        super.init(nibName: nil, bundle: nil)
        thumbnails.countLimit = 300
        title = switch kind {
        case .local: String(localized: "Chat Photos")
        case .group: String(localized: "Group Chat Photos")
        case .receipts: String(localized: "Receipt Originals")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        collectionView.allowsMultipleSelection = true
        collectionView.allowsMultipleSelectionDuringEditing = true
        collectionView.isEditing = true
        collectionView.contentInset.bottom = 96
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        setUpBar()
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        apply()
        Task { await load() }
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard loaded, groups.isEmpty else { return contentUnavailableConfiguration = nil }
        var empty = UIContentUnavailableConfiguration.empty()
        let side = CGSize(width: 56, height: 56)
        empty.image = MusubiIcon.uiImage(for: "photo.on.rectangle").map { icon in
            UIGraphicsImageRenderer(size: side).image { _ in icon.draw(in: CGRect(origin: .zero, size: side)) }
        }
        empty.text = String(localized: "Nothing Here")
        empty.secondaryText = error ?? String(localized: "Nothing is stored here yet.")
        contentUnavailableConfiguration = empty
    }

    private var note: String {
        switch kind {
        case .local: String(localized: "Deleting removes only this iPhone's saved copy. Cloud copies expire 30 days after upload and may no longer be available.")
        case .group: String(localized: "Deleting removes only this iPhone's saved copy. Cloud copies stay until 30 days after the trip ends, at most a year after upload, and may no longer be available after that.")
        case .receipts: String(localized: "Deleting removes only the original photo. The receipt, its record and the copy read by the AI stay.")
        }
    }

    private var selectedSources: [Source] {
        (collectionView.indexPathsForSelectedItems ?? []).compactMap { dataSource.itemIdentifier(for: $0) }
    }

    private static func layout() -> UICollectionViewCompositionalLayout {
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / 3), heightDimension: .fractionalWidth(1 / 3)))
        let row = NSCollectionLayoutGroup.horizontal(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalWidth(1 / 3)), repeatingSubitem: item, count: 3)
        row.interItemSpacing = .fixed(Spacing.xs)
        let section = NSCollectionLayoutSection(group: row)
        section.interGroupSpacing = Spacing.xs
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: Spacing.xl, trailing: Spacing.l)
        section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(56)),
            elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        let note = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(40)),
            elementKind: noteKind, alignment: .top)
        note.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l)
        configuration.boundarySupplementaryItems = [note]
        return UICollectionViewCompositionalLayout(section: section, configuration: configuration)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<String, Source> {
        let cell = UICollectionView.CellRegistration<StoragePhotoCell, Source> { [unowned self] cell, _, source in
            cell.configure(kind: kind)
            cell.source = source
            cell.loading = Task { [weak self, weak cell] in
                let image = await self?.thumbnail(for: source)
                guard !Task.isCancelled, let cell, cell.source == source else { return }
                cell.image = image
            }
        }
        let header = UICollectionView.SupplementaryRegistration<StoragePhotoGroupHeader>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] view, _, indexPath in
            configure(view, section: indexPath.section)
        }
        let noteView = UICollectionView.SupplementaryRegistration<StoragePhotoNoteView>(elementKind: Self.noteKind) { [unowned self] view, _, _ in
            view.configure(note: note, error: error)
        }
        let dataSource = UICollectionViewDiffableDataSource<String, Source>(collectionView: collectionView) { collectionView, indexPath, source in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: source)
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            kind == Self.noteKind
                ? collectionView.dequeueConfiguredReusableSupplementary(using: noteView, for: indexPath)
                : collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        return dataSource
    }

    private func setUpBar() {
        bar.backgroundColor = .cardBackground
        bar.alpha = 0
        barLabel.font = .monospacedDigitSystemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .body).pointSize, weight: .regular)
        barLabel.adjustsFontForContentSizeCategory = true
        deleteButton.configuration?.title = String(localized: "Delete")
        deleteButton.configuration?.image = MusubiIcon.glyph(for: "trash", side: 17)
        deleteButton.configuration?.imagePadding = Spacing.xs
        deleteButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        deleteButton.addAction(UIAction { [weak self] _ in self?.confirmDelete() }, for: .primaryActionTriggered)
        let row = UIStackView(arrangedSubviews: [barLabel, deleteButton])
        row.alignment = .center
        row.spacing = Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: bar.topAnchor, constant: Spacing.s),
            row.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -Spacing.s),
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Spacing.l),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -Spacing.s),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.m),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.m),
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.s),
        ])
    }

    private func apply() {
        var snapshot = NSDiffableDataSourceSnapshot<String, Source>()
        for group in groups {
            snapshot.appendSections([group.id])
            snapshot.appendItems(group.items.map(\.id), toSection: group.id)
        }
        dataSource.apply(snapshot, animatingDifferences: loaded)
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let view = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? StoragePhotoGroupHeader else { continue }
            configure(view, section: indexPath.section)
        }
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: Self.noteKind) {
            (collectionView.supplementaryView(forElementKind: Self.noteKind, at: indexPath) as? StoragePhotoNoteView)?.configure(note: note, error: error)
        }
        collectionView.collectionViewLayout.invalidateLayout()
        setNeedsUpdateContentUnavailableConfiguration()
        selectionChanged()
    }

    private func configure(_ view: StoragePhotoGroupHeader, section: Int) {
        let group = groups[section]
        view.configure(title: group.title, detail: String(localized: "\(group.items.count) items · \(group.byteCount.byteText)"))
        view.allSelected = isAllSelected(section: section)
        view.onToggle = { [unowned self] in
            guard let section = dataSource.snapshot().indexOfSection(group.id) else { return }
            toggleAll(section: section)
        }
    }

    private func isAllSelected(section: Int) -> Bool {
        let count = collectionView.numberOfItems(inSection: section)
        let selected = (collectionView.indexPathsForSelectedItems ?? []).filter { $0.section == section }.count
        return count > 0 && selected == count
    }

    private func toggleAll(section: Int) {
        let select = !isAllSelected(section: section)
        for item in 0..<collectionView.numberOfItems(inSection: section) {
            let indexPath = IndexPath(item: item, section: section)
            if select { collectionView.selectItem(at: indexPath, animated: false, scrollPosition: []) }
            else { collectionView.deselectItem(at: indexPath, animated: false) }
        }
        selectionChanged()
    }

    private func selectionChanged() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            (collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? StoragePhotoGroupHeader)?
                .allSelected = isAllSelected(section: indexPath.section)
        }
        let selected = Set(selectedSources)
        let bytes = groups.flatMap(\.items).filter { selected.contains($0.id) }.reduce(0) { $0 + $1.byteCount }
        if !selected.isEmpty { barLabel.text = String(localized: "\(selected.count) selected · \(bytes.byteText)") }
        deleteButton.isEnabled = !isDeleting
        UIView.animate(springDuration: 0.3, bounce: 0.15) {
            self.bar.alpha = selected.isEmpty ? 0 : 1
            self.bar.transform = selected.isEmpty ? CGAffineTransform(translationX: 0, y: 24) : .identity
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) { selectionChanged() }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) { selectionChanged() }

    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool { true }

    private func confirmDelete() {
        let count = selectedSources.count
        let alert = UIAlertController(title: String(localized: "Delete \(count) items?"), message: note, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
            Task { await self?.delete() }
        })
        present(alert, animated: true)
    }

    private func thumbnail(for source: Source) async -> UIImage? {
        let key = "\(source)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        let kind = kind, store = AppServices.store, size = Self.thumbnailSize
        let image: UIImage?
        switch source {
        case let .group(ledgerId, sha256, thumb):
            image = await GroupImageCache.shared.image(ledgerId: ledgerId, sha256: thumb ?? sha256)?.preparingThumbnail(of: size)
        case let .stored(id):
            image = await Task.detached(priority: .utility) {
                let data = kind == .receipts ? (try? store.receiptThumbnails(id: id).first) ?? (try? store.receiptImage(id: id, original: false)) : (try? store.messageImageData(id: id)) ?? nil
                return data.flatMap(UIImage.init(data:))?.preparingThumbnail(of: size)
            }.value
        }
        if let image { thumbnails.setObject(image, forKey: key) }
        return image
    }

    private func load() async {
        let kind = kind
        let store = AppServices.store
        if kind == .group {
            groups = Self.groups((try? store.storedGroupPhotos(owner: AppServices.photoOwner)) ?? [], store: store)
        } else {
            groups = await Task.detached(priority: .userInitiated) {
                switch kind {
                case .local, .group:
                    return ((try? store.photoGroups()) ?? []).map { group in
                        Group(id: group.id.description, title: group.ledgerName ?? String(localized: "Home Chat"),
                              items: group.photos.map { Item(id: .stored($0.id), byteCount: $0.byteCount) })
                    }
                case .receipts:
                    let originals = (try? store.receiptOriginals()) ?? []
                    return Dictionary(grouping: originals, by: \.ledgerName)
                        .map { Group(id: $0.key, title: $0.key, items: $0.value.map { Item(id: .stored($0.id), byteCount: $0.byteCount) }) }
                        .sorted { $0.byteCount > $1.byteCount }
                }
            }.value
        }
        apply()
        loaded = true
        setNeedsUpdateContentUnavailableConfiguration()
    }

    private static func groups(_ images: [StoredGroupPhoto], store: LedgerStore) -> [Group] {
        let names = (try? store.writer.read { db in
            try Ledger.filter(keys: Set(images.map(\.ledgerId.description))).fetchAll(db)
        }).map { Dictionary($0.map { ($0.id, $0.name) }, uniquingKeysWith: { $1 }) } ?? [:]
        return Dictionary(grouping: images, by: \.ledgerId)
            .map { ledgerId, images in
                Group(id: ledgerId.description, title: names[ledgerId] ?? String(localized: "Removed Trip"),
                      items: images.sorted { $0.createdAt > $1.createdAt }.map { Item(id: .group(ledgerId: $0.ledgerId, sha256: $0.sha256, thumb: $0.thumbnailSha256), byteCount: $0.byteCount) })
            }
            .sorted { $0.byteCount > $1.byteCount }
    }

    private func delete() async {
        isDeleting = true
        selectionChanged()
        let selected = selectedSources
        let stored = selected.compactMap { if case let .stored(id) = $0 { id } else { nil } }
        let shared = selected.compactMap { if case let .group(ledgerId, sha256, _) = $0 { (ledgerId: ledgerId, sha256: sha256) } else { nil } }
        let store = AppServices.store
        do {
            switch kind {
            case .local: try store.deleteImages(ids: stored)
            case .group:
                try store.deleteGroupPhotos(owner: AppServices.photoOwner, items: shared)
                GroupImageCache.shared.clear()
            case .receipts: try store.deleteReceiptOriginals(ids: stored)
            }
            error = nil
            for indexPath in collectionView.indexPathsForSelectedItems ?? [] { collectionView.deselectItem(at: indexPath, animated: false) }
        } catch {
            self.error = NetworkFailure.message(error)
        }
        isDeleting = false
        await load()
    }
}

private final class CapsuleBar: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.cornerCurve = .continuous
    }
}
