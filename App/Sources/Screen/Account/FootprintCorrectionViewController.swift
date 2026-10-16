import LedgerDomain
import MapKit
import UIKit

final class FootprintCorrectionViewController: UITableViewController {
    private var correction: FootprintCorrection
    private let onSave: (FootprintCorrection?) -> Void
    private let start = UIDatePicker()
    private let end = UIDatePicker()

    init(correction: FootprintCorrection, onSave: @escaping (FootprintCorrection?) -> Void) {
        self.correction = correction
        self.onSave = onSave
        super.init(style: .insetGrouped)
        title = String(localized: "Correct Activity")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        start.date = correction.range.start
        end.date = correction.range.end
        for picker in [start, end] { picker.datePickerMode = .dateAndTime }
        start.accessibilityLabel = String(localized: "Start")
        end.accessibilityLabel = String(localized: "End")
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: String(localized: "Save"), style: .done, target: self, action: #selector(save))
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "footprint-correction-save"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? 5 : 2 }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? String(localized: "Applies only to this location and these dates. Choose All Locations to correct a whole period. Changes take effect when you apply the analysis.") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
            if !state.isSelected && !state.isHighlighted { background.backgroundColor = .cardBackground }
            cell.backgroundConfiguration = background
        }
        var content = cell.defaultContentConfiguration()
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.accessoryView = nil
        cell.accessoryType = .none
        if indexPath.section == 1 {
            content.text = indexPath.row == 0 ? String(localized: "All Locations") : String(localized: "Remove Correction")
            content.textProperties.color = indexPath.row == 1 ? .systemRed : .label
        } else {
            switch indexPath.row {
            case 0, 1:
                content.text = indexPath.row == 0 ? String(localized: "Start") : String(localized: "End")
                cell.accessoryView = indexPath.row == 0 ? start : end
            case 2:
                content.text = String(localized: "Activity Type")
                content.secondaryText = correction.scene?.title ?? String(localized: "Automatic")
                cell.accessoryType = .disclosureIndicator
            case 3:
                content.text = String(localized: "Place Role")
                content.secondaryText = correction.role?.title ?? String(localized: "Automatic")
                cell.accessoryType = .disclosureIndicator
            default:
                content.text = String(localized: "Location")
                content.secondaryText = correction.center.map { String(format: "%.4f, %.4f", $0.latitude, $0.longitude) } ?? String(localized: "All Locations")
                cell.accessoryType = .disclosureIndicator
            }
        }
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        defer {
            if navigationController?.topViewController === self || navigationController == nil {
                tableView.deselectRow(at: indexPath, animated: true)
            }
        }
        if indexPath.section == 1 {
            if indexPath.row == 0 { correction.center = nil; tableView.reloadData() }
            else { onSave(nil); navigationController?.popViewController(animated: true) }
            return
        }
        switch indexPath.row {
        case 2:
            choose(title: String(localized: "Activity Type"), values: FootprintScene.allCases.map(\.title)) { [weak self] index in
                self?.correction.scene = index.map { FootprintScene.allCases[$0] }
            }
        case 3:
            choose(title: String(localized: "Place Role"), values: FootprintRole.allCases.map(\.title)) { [weak self] index in
                self?.correction.role = index.map { FootprintRole.allCases[$0] }
            }
        case 4:
            navigationController?.pushViewController(FootprintResidenceMapController(center: correction.center) { [weak self] point in
                self?.correction.center = point
                self?.tableView.reloadData()
            }, animated: true)
        default: break
        }
    }

    private func choose(title: String, values: [String], onSelect: @escaping (Int?) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Automatic"), style: .default) { [weak self] _ in onSelect(nil); self?.tableView.reloadData() })
        for (index, value) in values.enumerated() {
            alert.addAction(UIAlertAction(title: value, style: .default) { [weak self] _ in onSelect(index); self?.tableView.reloadData() })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    @objc private func save() {
        guard end.date > start.date, correction.scene != nil || correction.role != nil,
              correction.role != .residence || correction.center != nil else {
            let alert = UIAlertController(title: String(localized: "Check Your Correction"),
                                          message: String(localized: "Choose a type and an end after the start. A residence also needs a location."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return
        }
        correction.range = DateInterval(start: start.date, end: end.date)
        onSave(correction)
        navigationController?.popViewController(animated: true)
    }
}

private final class FootprintResidenceMapController: UIViewController {
    private let map = MKMapView()
    private let onSelect: (GeoPoint) -> Void
    private let center: GeoPoint?

    init(center: GeoPoint?, onSelect: @escaping (GeoPoint) -> Void) {
        self.center = center
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Center the Map on This Place")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        map.frame = view.bounds
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(map)
        let marker = UIImageView(image: MusubiIcon.uiImage(for: "mappin"))
        marker.tintColor = .tintColor
        marker.translatesAutoresizingMaskIntoConstraints = false
        marker.isAccessibilityElement = true
        marker.accessibilityLabel = String(localized: "Selected location at the center of the map")
        view.addSubview(marker)
        NSLayoutConstraint.activate([marker.centerXAnchor.constraint(equalTo: map.centerXAnchor), marker.bottomAnchor.constraint(equalTo: map.centerYAnchor),
                                     marker.widthAnchor.constraint(equalToConstant: 32), marker.heightAnchor.constraint(equalToConstant: 32)])
        if let center {
            map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
                                            latitudinalMeters: 2_000, longitudinalMeters: 2_000), animated: false)
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: String(localized: "Use This Location"), style: .done, target: self, action: #selector(selectCenter))
    }

    @objc private func selectCenter() {
        onSelect(GeoPoint(latitude: map.centerCoordinate.latitude, longitude: map.centerCoordinate.longitude))
        navigationController?.popViewController(animated: true)
    }
}
