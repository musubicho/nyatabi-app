import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

final class GroupPollComposerViewController: UITableViewController, UITextFieldDelegate {
    private enum Section: Int, CaseIterable { case question, options, rules }

    static let durations = [10, 30, 60, 120, 180, 360, 720, 1440]
    private static let locator = CLLocationManager()

    private var question = ""
    private var options = [GroupPollDraft.Option(text: ""), GroupPollDraft.Option(text: "")]
    private var multi = true
    private var minutes = 30
    private var sending = false
    private let ledgerId: EntityID
    private let onSend: (GroupPollDraft) async throws -> Void

    init(ledgerId: EntityID, onSend: @escaping (GroupPollDraft) async throws -> Void) {
        self.ledgerId = ledgerId
        self.onSend = onSend
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "New Poll")
        tableView.backgroundColor = .pageBackground
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.keyboardDismissMode = .interactive
        tableView.register(GroupPollFieldCell.self, forCellReuseIdentifier: GroupPollFieldCell.reuse)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "plain")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.send() })
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Send")
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "group-poll-send"
        updateSend()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (tableView.cellForRow(at: IndexPath(row: 0, section: Section.question.rawValue)) as? GroupPollFieldCell)?.field.becomeFirstResponder()
    }

    private var draft: GroupPollDraft? {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = options.compactMap { option -> GroupPollDraft.Option? in
            let text = option.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : GroupPollDraft.Option(text: String(text.prefix(100)), point: option.point)
        }
        guard !text.isEmpty, choices.count >= 2 else { return nil }
        return GroupPollDraft(question: String(text.prefix(200)), multi: multi, closesInMinutes: minutes, options: choices)
    }

    private func updateSend() {
        navigationItem.rightBarButtonItem?.isEnabled = draft != nil && !sending
    }

    private func send() {
        guard let draft, !sending else { return }
        sending = true
        updateSend()
        Task { [weak self] in
            do {
                try await self?.onSend(draft)
            } catch {
                Toast.show(String(localized: "Couldn't send"), detail: NetworkFailure.message(error), style: .failure)
                self?.sending = false
                self?.updateSend()
            }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section.allCases[section] {
        case .question: 1
        case .options: options.count + (options.count < GroupPoll.maxOptions ? 1 : 0)
        case .rules: 2
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section.allCases[section] {
        case .question: String(localized: "Question")
        case .options: String(localized: "Options")
        case .rules: String(localized: "Rules")
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        Section(rawValue: section) == .rules ? String(localized: "It also closes as soon as everyone using Nyatabi has voted.") : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch Section.allCases[indexPath.section] {
        case .question:
            return field(indexPath, text: question, placeholder: String(localized: "What should we eat tonight?"), identifier: "group-poll-question")
        case .options where indexPath.row < options.count:
            let cell = field(indexPath, text: options[indexPath.row].text, placeholder: String(localized: "Option \(indexPath.row + 1)"),
                             identifier: "group-poll-option-\(indexPath.row)")
            (cell as? GroupPollFieldCell)?.showPin(options[indexPath.row].point, index: indexPath.row, menu: pinMenu(cell, row: indexPath.row)) { [weak self, weak cell] in
                guard let cell, let row = self?.tableView.indexPath(for: cell)?.row else { return }
                self?.choosePlace(for: row)
            }
            return cell
        case .options:
            let cell = plain(indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Add Option")
            content.textProperties.color = .accent
            content.image = MusubiIcon.uiImage(for: "plus", side: 18)
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "group-poll-add-row"
            return cell
        case .rules where indexPath.row == 0:
            let cell = plain(indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Multiple Choice")
            cell.contentConfiguration = content
            let toggle = UISwitch()
            toggle.isOn = multi
            toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.multi = toggle?.isOn ?? true }, for: .valueChanged)
            cell.editingAccessoryView = toggle
            return cell
        case .rules:
            let cell = plain(indexPath)
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Closes In")
            cell.contentConfiguration = content
            var configuration = UIButton.Configuration.plain()
            configuration.title = Self.label(minutes)
            configuration.baseForegroundColor = .secondaryLabel
            let button = UIButton(configuration: configuration)
            button.showsMenuAsPrimaryAction = true
            button.menu = UIMenu(children: Self.durations.map { value in
                UIAction(title: Self.label(value), state: value == minutes ? .on : .off) { [weak self] _ in
                    self?.minutes = value
                    self?.tableView.reloadRows(at: [indexPath], with: .none)
                }
            })
            button.sizeToFit()
            cell.editingAccessoryView = button
            return cell
        }
    }

    static func label(_ minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    private func plain(_ indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "plain", for: indexPath)
        cell.backgroundColor = .cardBackground
        cell.editingAccessoryView = nil
        return cell
    }

    private func field(_ indexPath: IndexPath, text: String, placeholder: String, identifier: String) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: GroupPollFieldCell.reuse, for: indexPath) as? GroupPollFieldCell else { return UITableViewCell() }
        cell.backgroundColor = .cardBackground
        cell.field.text = text
        cell.field.placeholder = placeholder
        cell.field.accessibilityIdentifier = identifier
        cell.field.delegate = self
        cell.showPin(nil, index: nil, menu: nil, onPin: nil)
        cell.onChange = { [weak self, weak cell] value in
            guard let self, let cell, let path = tableView.indexPath(for: cell) else { return }
            if path.section == Section.question.rawValue { question = value } else if path.row < options.count { options[path.row].text = value }
            updateSend()
        }
        return cell
    }

    private func pinMenu(_ cell: UITableViewCell, row: Int) -> UIMenu? {
        guard options[row].point != nil else { return nil }
        let current = { [weak self, weak cell] in cell.flatMap { self?.tableView.indexPath(for: $0)?.row } }
        return UIMenu(children: [
            UIAction(title: String(localized: "Change Place"), musubi: "mappin") { [weak self] _ in current().map { self?.choosePlace(for: $0) } },
            UIAction(title: String(localized: "Remove Place"), musubi: "trash", attributes: .destructive) { [weak self] _ in current().map { self?.pin(nil, to: $0) } },
        ])
    }

    private func choosePlace(for row: Int) {
        let center = options[row].point.map { CLLocation(latitude: $0.lat, longitude: $0.lng) } ?? Self.locator.location
        let region = center.map { MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: 1_000, longitudinalMeters: 1_000) }
        let query = options[row].text.trimmingCharacters(in: .whitespacesAndNewlines)
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: query, coordinate: nil, region: region, ledgerId: ledgerId, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.pointOfInterest, .address]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { _ in }, onCancel: { [weak self] in self?.dismiss(animated: true) }, selectionLimit: 1, onFinish: { [weak self] places in
            self?.dismiss(animated: true)
            guard let place = places.first else { return }
            self?.pin(GroupPoint(lat: place.latitude, lng: place.longitude, name: place.name, address: place.address,
                                 providerId: place.providerId, provider: place.provider), to: row)
        })
        chooser = controller
        present(controller, animated: true)
    }

    private func pin(_ point: GroupPoint?, to row: Int) {
        guard options.indices.contains(row) else { return }
        options[row].point = point
        if let name = point?.name, options[row].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { options[row].text = String(name.prefix(100)) }
        tableView.reloadRows(at: [IndexPath(row: row, section: Section.options.rawValue)], with: .none)
        updateSend()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == Section.options.rawValue, indexPath.row == options.count else { return }
        options.append(GroupPollDraft.Option(text: ""))
        tableView.reloadSections([Section.options.rawValue], with: .automatic)
        (tableView.cellForRow(at: IndexPath(row: options.count - 1, section: indexPath.section)) as? GroupPollFieldCell)?.field.becomeFirstResponder()
        updateSend()
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        indexPath.section == Section.options.rawValue && indexPath.row < options.count && options.count > 2 ? .delete : .none
    }

    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        self.tableView(tableView, editingStyleForRowAt: indexPath) != .none
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        options.remove(at: indexPath.row)
        tableView.reloadSections([Section.options.rawValue], with: .automatic)
        updateSend()
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == Section.options.rawValue && indexPath.row < options.count
    }

    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath, toProposedIndexPath proposed: IndexPath) -> IndexPath {
        guard proposed.section == Section.options.rawValue else { return source }
        return IndexPath(row: min(proposed.row, options.count - 1), section: proposed.section)
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        options.insert(options.remove(at: source.row), at: destination.row)
    }
}

final class GroupPollFieldCell: UITableViewCell {
    static let reuse = "field"
    let field = UITextField()
    var onChange: (String) -> Void = { _ in }
    private let place = UILabel()
    private let text = UIStackView()
    private let pin = UIButton.capsule(.kin)
    private var onPin: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .done
        field.addAction(UIAction { [weak self] _ in self?.onChange(self?.field.text ?? "") }, for: .editingChanged)
        place.font = .preferredFont(forTextStyle: .footnote)
        place.textColor = .secondaryLabel
        place.adjustsFontForContentSizeCategory = true
        pin.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6)
        pin.accessibilityLabel = String(localized: "Pin a Place")
        pin.setContentHuggingPriority(.required, for: .horizontal)
        pin.setContentCompressionResistancePriority(.required, for: .horizontal)
        pin.addAction(UIAction { [weak self] _ in
            guard self?.pin.showsMenuAsPrimaryAction == false else { return }
            self?.onPin?()
        }, for: .primaryActionTriggered)
        text.addArrangedSubview(field)
        text.addArrangedSubview(place)
        text.axis = .vertical
        text.isLayoutMarginsRelativeArrangement = true
        let row = UIStackView(arrangedSubviews: [text, pin])
        row.alignment = .center
        row.spacing = Spacing.s
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func showPin(_ point: GroupPoint?, index: Int?, menu: UIMenu?, onPin: (() -> Void)?) {
        self.onPin = onPin
        pin.isHidden = onPin == nil
        pin.configuration?.image = point == nil ? MusubiIcon.glyph(for: "mappin", side: 15)?.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
            : MusubiIcon.uiImage(for: "mappin", side: 15)
        pin.menu = menu
        pin.showsMenuAsPrimaryAction = menu != nil
        pin.accessibilityIdentifier = index.map { "group-poll-pin-\($0)" }
        pin.accessibilityValue = point?.name
        place.text = point.map { $0.name ?? String(localized: "Pinned spot") }
        place.isHidden = point == nil
        text.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: point == nil ? 0 : Spacing.s, trailing: 0)
    }
}
