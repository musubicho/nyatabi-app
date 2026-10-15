import LedgerDomain
import UIKit

final class FootprintReviewViewController: UIViewController, UICollectionViewDelegate {
    private let recorder = FootprintRecorder.shared
    private let recognition = FootprintRecognition.shared
    private var groups: [[FootprintVisit]] = []
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var revision: Int?
    private var task: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Review Places")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .clear
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: String(localized: "Retry"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            recognition.start(store: recorder.store)
        })
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .clear
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "footprint-review-list"
        view.addSubview(collectionView)
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in self?.configure(cell, id) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, path, id in view.dequeueConfiguredReusableCell(using: registration, for: path, item: id) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        revision = nil
        setNeedsUpdateProperties()
    }

    override func updateProperties() {
        super.updateProperties()
        let current = recognition.revision + recorder.revision
        navigationItem.rightBarButtonItem?.isEnabled = !recognition.isRunning
        guard revision != current else { return }
        revision = current
        task?.cancel()
        let store = recorder.store
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { try? FootprintBrowserData.load(store) }.value
            guard let self, !Task.isCancelled else { return }
            groups = result?.reviewGroups ?? []
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(groups.isEmpty ? ["empty"] : groups.compactMap { $0.first?.cityID })
            snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
            await dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ id: String) {
        var content = UIListContentConfiguration.subtitleCell()
        if let visits = groups.first(where: { $0.first?.cityID == id }), let first = visits.first, let country = first.countryCode, let name = first.city {
            content.text = FootprintPlaceNames.shared.name(countryCode: country, city: name, at: first.center)
            content.secondaryText = evidence(visits) + "\n" + String(localized: "Sparse location records. Confirm a visit or mark as passing through.")
            content.image = MusubiIcon.uiImage(for: "mappin")
            content.imageProperties.maximumSize = CGSize(width: 26, height: 26)
            cell.accessories = [.disclosureIndicator()]
        } else {
            content.text = String(localized: "No places awaiting confirmation.")
            content.secondaryText = String(localized: "Unidentified locations can be retried when a network connection is available.")
            cell.accessories = []
        }
        content.secondaryTextProperties.numberOfLines = 0
        cell.contentConfiguration = content
        cell.backgroundConfiguration = .clear()
        cell.accessibilityIdentifier = "footprint-review-\(id)"
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath), let visits = groups.first(where: { $0.first?.cityID == id }), let first = visits.first,
              let country = first.countryCode, let city = first.city else { return }
        let alert = UIAlertController(title: FootprintPlaceNames.shared.name(countryCode: country, city: city, at: first.center),
                                      message: evidence(visits) + "\n\n" + String(localized: "Apply this choice to the pending records for this city."), preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: String(localized: "Confirm Visit"), style: .default) { [weak self] _ in self?.decide(country, city, .visited) })
        alert.addAction(UIAlertAction(title: String(localized: "Only Passing Through"), style: .default) { [weak self] _ in self?.decide(country, city, .transit) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.popoverPresentationController?.sourceView = collectionView.cellForItem(at: indexPath)
        present(alert, animated: true)
    }

    private func evidence(_ visits: [FootprintVisit]) -> String {
        guard let first = visits.first, let last = visits.map(\.endedAt).max() else { return "" }
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        formatter.timeZone = first.timeZone
        let dates = formatter.string(from: first.startedAt, to: last)
        return dates + " · " + String(localized: "Recorded days: \(Set(visits.flatMap(\.dates)).count)")
    }

    private func decide(_ country: String, _ city: String, _ decision: FootprintVisit.Decision) {
        do {
            try recorder.store.decideVisits(countryCode: country, city: city, decision: decision)
            recorder.noteImported()
            revision = nil
            setNeedsUpdateProperties()
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't update this place."), message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
        }
    }
}
