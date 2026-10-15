import LedgerDomain
import MapKit
import SwiftUI
import UIKit

private final class LifetimeLines: MKMultiPolyline {
    var trip = false
}

final class LifetimeMapViewController: UIViewController, MKMapViewDelegate, UICollectionViewDelegate {
    private static let budget = 10_000
    private static let visibleNames = 30

    private let recorder = FootprintRecorder.shared
    private let mapView = MKMapView()
    private let panel = UIView()
    private let stats = UIStackView()
    private let ranges = ChoiceChips(titles: [String(localized: "All Time"), String(localized: "This Year"), String(localized: "This Month")], identifier: "lifetime-range")
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var summary = LifetimeSummary()
    private var range = 0
    private var gate = LifetimeReloadGate()
    private var loadToken = 0
    private var fitted = false
    private var retry: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Lifetime Footprint")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .pageBackground
        mapView.delegate = self
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsUserLocation = false
        mapView.layoutMargins.bottom = 0
        ranges.onSelect = { [weak self] index in
            self?.range = index
            self?.setNeedsUpdateProperties()
        }
        setUpPanel()
        for subview in [mapView, panel] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.45),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let covered = panel.frame.height - view.safeAreaInsets.bottom + Spacing.s
        if mapView.layoutMargins.bottom != covered { mapView.layoutMargins.bottom = covered }
    }

    override func updateProperties() {
        super.updateProperties()
        ranges.update(selected: range, enabled: true)
        switch gate.decide(revision: recorder.revision, range: range, now: Date()) {
        case .load(let refit):
            loadToken += 1
            let token = loadToken, interval = interval(for: range)
            Task { [weak self, recorder] in
                let summary = await recorder.lifetime(within: interval, budget: Self.budget)
                guard let self, loadToken == token else { return }
                self.summary = summary
                render(refit: refit)
            }
        case .wait(let seconds):
            retry?.cancel()
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.setNeedsUpdateProperties()
            }
        case .none:
            break
        }
        for city in summary.cities.prefix(Self.visibleNames) {
            _ = FootprintPlaceNames.shared.name(countryCode: city.countryCode, city: city.city, at: city.center)
        }
        reloadCities()
    }

    private func setUpPanel() {
        panel.backgroundColor = .pageBackground
        panel.layer.cornerRadius = 28
        panel.layer.cornerCurve = .continuous
        panel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.12
        panel.layer.shadowRadius = 20
        panel.layer.shadowOffset = CGSize(width: 0, height: -4)
        stats.axis = .horizontal
        stats.distribution = .fillEqually
        stats.spacing = Spacing.s
        let legend = UIStackView(arrangedSubviews: [Self.legend(String(localized: "Trips"), .tintColor), Self.legend(String(localized: "Everyday"), .kin)])
        legend.axis = .horizontal
        legend.spacing = Spacing.l
        let filters = UIStackView(arrangedSubviews: [ranges, legend])
        filters.axis = .vertical
        filters.alignment = .leading
        filters.spacing = Spacing.m
        var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        list.backgroundColor = .pageBackground
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: list))
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        collectionView.contentInset.top = -Spacing.l
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [unowned self] cell, _, id in configure(cell, id) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
        let column = UIStackView(arrangedSubviews: [stats, filters])
        column.axis = .vertical
        column.spacing = Spacing.l
        column.isLayoutMarginsRelativeArrangement = true
        column.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.xl, leading: Spacing.l, bottom: 0, trailing: Spacing.l)
        for subview in [column, collectionView] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: panel.topAnchor),
            column.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: column.bottomAnchor, constant: Spacing.s),
            collectionView.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
    }

    private func render(refit: Bool) {
        mapView.removeOverlays(mapView.overlays)
        for trip in [false, true] {
            let lines = summary.segments.filter { $0.trip == trip && $0.points.count > 1 }.map { segment in
                MKPolyline(coordinates: segment.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }, count: segment.points.count)
            }
            guard !lines.isEmpty else { continue }
            let overlay = LifetimeLines(lines)
            overlay.trip = trip
            mapView.addOverlay(overlay)
        }
        let kilometers = (summary.meters / 1_000).formatted(.number.precision(.fractionLength(0)))
        let values = [("\(summary.cities.count)", String(localized: "Cities")), ("\(summary.countries)", String(localized: "Countries")), (kilometers, String(localized: "km"))]
        stats.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (value, label) in values { stats.addArrangedSubview(Self.stat(value, label)) }
        if refit || !fitted { fit() }
        setNeedsUpdateProperties()
    }

    private func fit() {
        let rect = mapView.overlays.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        guard !rect.isNull else { return }
        let bottom = view.bounds.height * 0.45 + Spacing.l
        mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: view.safeAreaInsets.top + 48, left: 48, bottom: bottom, right: 48), animated: fitted)
        fitted = true
    }

    private func reloadCities() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(summary.cities.isEmpty ? ["empty"] : summary.cities.map(Self.id))
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: UICollectionViewListCell, _ id: String) {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        cell.backgroundConfiguration = background
        guard let city = summary.cities.first(where: { Self.id($0) == id }) else {
            var configuration = UIListContentConfiguration.cell()
            configuration.text = String(localized: "Cities you reach will appear here.")
            configuration.textProperties.color = .secondaryLabel
            cell.contentConfiguration = configuration
            return
        }
        let trip = summary.trips.first { $0.interval.contains(city.lastAt) }
        let when = city.lastAt.formatted(Calendar.current.isDate(city.lastAt, equalTo: Date(), toGranularity: .year) ? .dateTime.month().day() : .dateTime.year().month().day())
        let subtitle = "\(trip?.name ?? String(localized: "Everyday")) · \(when)"
        let name = FootprintPlaceNames.shared.name(countryCode: city.countryCode, city: city.city, at: city.center)
        cell.contentConfiguration = UIHostingConfiguration {
            TileRow(name, subtitle: subtitle, symbol: "mappin", color: trip == nil ? .kin : .accentColor)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath), let city = summary.cities.first(where: { Self.id($0) == id }) else { return }
        let center = CLLocationCoordinate2D(latitude: city.center.latitude, longitude: city.center.longitude)
        mapView.setVisibleMapRect(MKCircle(center: center, radius: 15_000).boundingMapRect, edgePadding: UIEdgeInsets(top: 0, left: 0, bottom: view.bounds.height * 0.45, right: 0), animated: true)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let lines = overlay as? LifetimeLines else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKMultiPolylineRenderer(multiPolyline: lines)
        renderer.strokeColor = lines.trip ? .tintColor : .kin
        renderer.lineWidth = lines.trip ? 3.5 : 2.5
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }

    private func interval(for range: Int) -> DateInterval? {
        let calendar = Calendar.current
        let now = Date()
        switch range {
        case 1: return calendar.dateInterval(of: .year, for: now)
        case 2: return calendar.dateInterval(of: .month, for: now)
        default: return nil
        }
    }

    private static func id(_ city: LifetimeCity) -> String { "\(city.countryCode)|\(city.city)" }

    private static func stat(_ value: String, _ label: String) -> UIView {
        let number = UILabel()
        number.text = value
        number.font = UIFont.monospacedDigitSystemFont(ofSize: 24, weight: .semibold).rounded()
        number.adjustsFontSizeToFitWidth = true
        number.minimumScaleFactor = 0.6
        let caption = UILabel()
        caption.text = label
        caption.font = .appPreferredFont(forTextStyle: .footnote)
        caption.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [number, caption])
        stack.axis = .vertical
        stack.spacing = 2
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: Spacing.m, leading: Spacing.m, bottom: Spacing.m, trailing: Spacing.m)
        stack.backgroundColor = .cardBackground
        stack.layer.cornerRadius = Spacing.radius
        stack.layer.cornerCurve = .continuous
        stack.isAccessibilityElement = true
        stack.accessibilityLabel = "\(value) \(label)"
        return stack
    }

    private static func legend(_ title: String, _ color: UIColor) -> UIView {
        let swatch = UIView()
        swatch.backgroundColor = color
        swatch.layer.cornerRadius = 1.5
        swatch.widthAnchor.constraint(equalToConstant: 16).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 3).isActive = true
        let label = UILabel()
        label.text = title
        label.font = .appPreferredFont(forTextStyle: .caption1)
        label.textColor = .secondaryLabel
        let row = UIStackView(arrangedSubviews: [swatch, label])
        row.spacing = Spacing.xs + 2
        row.alignment = .center
        return row
    }
}

private extension UIFont {
    func rounded() -> UIFont {
        fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: pointSize) } ?? self
    }
}
