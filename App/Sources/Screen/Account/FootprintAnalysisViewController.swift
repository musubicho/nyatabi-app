import LedgerDomain
import UIKit

final class FootprintAnalysisViewController: UITableViewController {
    enum Item: Hashable { case scope, start, end, context, analyze, status, group(String), correction(UUID), residence, more }
    let model: FootprintAnalysis
    var dataSource: UITableViewDiffableDataSource<Int, Item>!
    var allTime = true
    let start = UIDatePicker()
    let end = UIDatePicker()
    private var asked = false
    private var visibleGroups = 100

    init(batch: UUID? = nil, range: DateInterval? = nil, context: FootprintContext? = nil) {
        model = FootprintAnalysis(batch: batch)
        super.init(style: .insetGrouped)
        title = String(localized: "Reanalyze Footprints")
        if let range { model.range = range; allTime = false }
        if let context { model.context = context; model.contextWasChosen = true; asked = true }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        tableView.accessibilityIdentifier = "footprint-analysis"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        dataSource = UITableViewDiffableDataSource(tableView: tableView) { [weak self] table, path, item in
            let cell = table.dequeueReusableCell(withIdentifier: "row", for: path)
            self?.configure(cell, item: item)
            return cell
        }
        start.date = allTime ? Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now : model.range.start
        end.date = allTime ? .now : model.range.end
        for picker in [start, end] {
            picker.datePickerMode = .dateAndTime
            picker.addAction(UIAction { [weak self] _ in self?.datesChanged() }, for: .valueChanged)
        }
        start.accessibilityLabel = String(localized: "Start")
        end.accessibilityLabel = String(localized: "End")
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "checkmark"), style: .done, target: self, action: #selector(apply))
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Apply")
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "footprint-analysis-apply"
        model.analyze()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true { model.cancel() }
    }

    override func updateProperties() {
        super.updateProperties()
        reload()
        if !asked, model.progress == nil, model.error == nil, model.needsContext, viewIfLoaded?.window != nil, presentedViewController == nil {
            asked = true
            askContext()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateProperties()
    }

    func reload() {
        guard dataSource != nil else { return }
        let busy = model.progress != nil
        navigationItem.rightBarButtonItem?.isEnabled = !busy && model.error == nil && !model.results.isEmpty && !model.hasConflict && !model.applied
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0, 1, 2, 3])
        snapshot.appendItems((model.batch == nil ? [.scope] + (allTime ? [] : [.start, .end]) : []) + [.context, .analyze], toSection: 0)
        snapshot.appendItems([.status], toSection: 1)
        if model.groups.isEmpty { visibleGroups = 100 }
        snapshot.appendItems(model.groups.prefix(visibleGroups).map { .group($0.id) }, toSection: 2)
        if model.groups.count > visibleGroups { snapshot.appendItems([.more], toSection: 2) }
        snapshot.appendItems(model.corrections.map { .correction($0.id) } + [.residence], toSection: 3)
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { existing.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func configure(_ cell: UITableViewCell, item: Item) {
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
        cell.accessibilityIdentifier = nil
        cell.selectionStyle = .default
        switch item {
        case .scope:
            content.text = String(localized: "All History")
            let toggle = UISwitch()
            toggle.isOn = allTime
            toggle.isEnabled = model.progress == nil
            toggle.addAction(UIAction { [weak self] _ in self?.allTime = toggle.isOn; self?.datesChanged() }, for: .valueChanged)
            cell.accessoryView = toggle
        case .start, .end:
            content.text = item == .start ? String(localized: "Start") : String(localized: "End")
            cell.accessoryView = item == .start ? start : end
        case .context:
            content.text = String(localized: "Record Type")
            content.secondaryText = model.context.title
            cell.accessoryType = .disclosureIndicator
        case .analyze:
            content.text = model.progress == nil ? String(localized: "Analyze Again") : String(localized: "Cancel Analysis")
            cell.accessibilityIdentifier = "footprint-analysis-run"
        case .status: configureStatus(&content)
        case .group(let id):
            guard let group = model.groups.first(where: { $0.id == id }) else { return }
            content.text = "\(group.date) · \(group.assessment.scene.title) · \(group.assessment.role.title)"
            content.secondaryText = group.assessment.evidence.title + "\n" + group.range.start.formatted(date: .abbreviated, time: .shortened)
                + " – " + group.range.end.formatted(date: .abbreviated, time: .shortened)
            cell.accessoryType = .disclosureIndicator
        case .correction(let id):
            guard let correction = model.corrections.first(where: { $0.id == id }) else { return }
            content.text = [correction.scene?.title, correction.role?.title].compactMap(\.self).joined(separator: " · ")
            content.secondaryText = correction.range.start.formatted(date: .abbreviated, time: .shortened) + " – "
                + correction.range.end.formatted(date: .abbreviated, time: .shortened)
            cell.accessoryType = .disclosureIndicator
        case .more:
            content.text = String(localized: "Show More Activities")
            cell.accessibilityIdentifier = "footprint-analysis-more"
        case .residence:
            content.text = String(localized: "Add a Past Residence")
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityIdentifier = "footprint-analysis-residence"
        }
        cell.contentConfiguration = content
    }

    private func configureStatus(_ content: inout UIListContentConfiguration) {
        if let progress = model.progress { content.text = String(localized: "Analyzing… \(progress.formatted(.percent.precision(.fractionLength(0))))") }
        else if let error = model.error { content.text = error }
        else if model.hasConflict { content.text = FootprintEvidence.conflict.title }
        else if model.applied { content.text = String(localized: "Analysis applied") }
        else if model.groups.isEmpty { content.text = String(localized: "No recorded activity in this range.") }
        else {
            content.text = String(localized: "Classification changes on \(model.changedDays) days")
            let count = model.groups.filter { $0.assessment.scene == .uncertain }.count
            content.secondaryText = String(localized: "\(count) activity groups are not yet determined. Review a row to correct its dates, location or type. Existing history changes only when you apply.")
        }
    }

    func datesChanged() {
        model.cancel()
        model.groups = []
        guard allTime || end.date > start.date else { model.error = String(localized: "End must be after start."); return }
        model.range = allTime ? DateInterval(start: .distantPast, end: .distantFuture) : DateInterval(start: start.date, end: end.date)
        model.error = String(localized: "Analyze again to preview this range.")
        reload()
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        defer {
            if navigationController?.topViewController === self || navigationController == nil {
                tableView.deselectRow(at: indexPath, animated: true)
            }
        }
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        if item == .analyze { if model.progress != nil { model.cancel() } else { model.analyze() }; return }
        guard model.progress == nil else { return }
        switch item {
        case .more:
            visibleGroups += 100
            reload()
        case .context: askContext()
        case .group(let id):
            guard let group = model.groups.first(where: { $0.id == id }) else { return }
            let existing = model.corrections.filter { $0.contains(group.assessment.fix) }
            if existing.count == 1, let correction = existing.first { edit(correction) }
            else { edit(FootprintCorrection(range: group.range, center: group.assessment.center)) }
        case .correction(let id):
            guard let correction = model.corrections.first(where: { $0.id == id }) else { return }
            edit(correction)
        case .residence:
            let range = allTime ? DateInterval(start: start.date, end: max(end.date, start.date.addingTimeInterval(1))) : model.range
            edit(FootprintCorrection(range: range, center: model.groups.first?.assessment.center, role: .residence))
        default: break
        }
    }

    func askContext() {
        let alert = UIAlertController(title: String(localized: "What does this record contain?"),
                                      message: String(localized: "This helps distinguish daily activity from temporary travel. You can continue without choosing."), preferredStyle: .alert)
        for context in FootprintContext.allCases {
            alert.addAction(UIAlertAction(title: context.title, style: .default) { [weak self] _ in
                guard let self else { return }
                asked = true
                model.context = context
                model.contextWasChosen = true
                model.analyze(reload: false)
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Not Now"), style: .cancel) { [weak self] _ in self?.asked = true })
        present(alert, animated: true)
    }

    func edit(_ correction: FootprintCorrection) {
        let controller = FootprintCorrectionViewController(correction: correction) { [weak self] value in
            guard let self else { return }
            model.corrections.removeAll { $0.id == correction.id }
            if let value { model.corrections.append(value) }
            model.analyze(reload: false)
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    @objc private func apply() {
        navigationItem.rightBarButtonItem?.isEnabled = false
        Task { [weak self] in
            guard let self else { return }
            do { try await model.apply() } catch { model.error = error.localizedDescription }
        }
    }
}
