import LedgerDomain
import SwiftUI
import UIKit

// Every row an import card would write, opened from the card's "Show all rows". Wrapped in a UINavigationController by the
// presenter: the nav bar carries the close button, the ledger name and the file name.
@MainActor final class ImportPreviewViewController: UIViewController {
    private enum Segment { case expenses, skipped, plans, people }

    private enum Section: Hashable {
        // nil is the rows without a date, listed last.
        case day(String?)
        case skipped, plans, people
    }

    private enum Item: Hashable {
        case expense(Int), skipped(Int), plan(Int), person(Int)
    }

    private let preview: ImportPreview
    private let subtitle: String?
    private let myName: String?
    private let canImport: Bool
    private let onImport: @MainActor () -> Void
    // Row indices per day, in the preview's order (by day, no-date rows last).
    private let days: [(day: String?, rows: [Int])]
    private let plans: [Int]
    private let segments: [Segment]

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let picker = UISegmentedControl()
    private let importButton = UIButton(type: .system)
    private var segment: Segment

    init(preview: ImportPreview, title: String, subtitle: String?, myName: String?, canImport: Bool, onImport: @escaping @MainActor () -> Void) {
        self.preview = preview
        self.subtitle = subtitle
        self.myName = myName
        self.canImport = canImport
        self.onImport = onImport
        var days: [(day: String?, rows: [Int])] = []
        for (index, row) in preview.rows.enumerated() {
            if let last = days.indices.last, days[last].day == row.day { days[last].rows.append(index) } else { days.append((row.day, [index])) }
        }
        self.days = days
        plans = preview.plans.indices.sorted {
            let lhs = preview.plans[$0].value, rhs = preview.plans[$1].value
            return (lhs.startDate ?? "~", lhs.startTime ?? "", $0) < (rhs.startDate ?? "~", rhs.startTime ?? "", $1)
        }
        var segments: [Segment] = []
        if !preview.rows.isEmpty { segments.append(.expenses) }
        if !preview.skipped.isEmpty { segments.append(.skipped) }
        if !preview.plans.isEmpty { segments.append(.plans) }
        if (preview.people?.count ?? 0) > 1 { segments.append(.people) }
        self.segments = segments.isEmpty ? [.expenses] : segments
        segment = self.segments[0]
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.subtitle = subtitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        setUpPicker()
        setUpCollectionView()
        setUpImportButton()
        reload()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Keep the last row scrollable above the floating Import button.
        let inset = importButton.isHidden ? 0 : max(0, view.bounds.maxY - importButton.frame.minY - view.safeAreaInsets.bottom) + Spacing.s
        if collectionView.contentInset.bottom != inset {
            collectionView.contentInset.bottom = inset
            collectionView.verticalScrollIndicatorInsets.bottom = inset
        }
    }

    private func setUpPicker() {
        for (index, segment) in segments.enumerated() {
            picker.insertSegment(action: UIAction(title: title(for: segment)) { [weak self] _ in
                self?.segment = segment
                self?.reload()
            }, at: index, animated: false)
        }
        picker.selectedSegmentIndex = 0
        picker.isHidden = segments.count < 2
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.s),
            picker.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    private func title(for segment: Segment) -> String {
        switch segment {
        case .expenses: String(localized: "Expenses \(preview.rows.count)")
        case .skipped: String(localized: "Skipped \(preview.skipped.count)")
        case .plans: String(localized: "Plans \(preview.plans.count)")
        case .people: String(localized: "Per Person")
        }
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            if case .day = dataSource.sectionIdentifier(for: index) { configuration.headerMode = .supplementary }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.allowsSelection = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(collectionView, belowSubview: picker)
        NSLayoutConstraint.activate([
            picker.isHidden
                ? collectionView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor)
                : collectionView.topAnchor.constraint(equalTo: picker.bottomAnchor, constant: Spacing.s),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in
            cell.contentConfiguration = content(for: item)
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = .cardBackground
            cell.backgroundConfiguration = background
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] view, _, indexPath in
            guard case .day(let day) = dataSource.sectionIdentifier(for: indexPath.section) else {
                view.contentConfiguration = nil
                return
            }
            let rows = days.first { $0.day == day }?.rows.map { preview.rows[$0] } ?? []
            view.contentConfiguration = UIHostingConfiguration { ImportDayHeader(day: day, rows: rows, settlement: preview.settlement) }
                .margins(.horizontal, Spacing.xs).margins(.top, Spacing.m).margins(.bottom, Spacing.s)
        }
        dataSource.supplementaryViewProvider = { view, kind, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func setUpImportButton() {
        var configuration = UIButton.Configuration.prominentGlass()
        configuration.buttonSize = .large
        configuration.title = preview.rows.isEmpty ? String(localized: "Import") : String(localized: "Import \(preview.rows.count) expenses")
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .body).pointSize, weight: .semibold)
            return attributes
        }
        importButton.configuration = configuration
        importButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let onImport = onImport
            dismiss(animated: true) { onImport() }
        }, for: .primaryActionTriggered)
        importButton.isHidden = !canImport
        importButton.accessibilityIdentifier = "import-preview-import"
        importButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(importButton)
        NSLayoutConstraint.activate([
            importButton.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            importButton.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            importButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.s),
        ])
    }

    private func reload() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        switch segment {
        case .expenses:
            for day in days {
                snapshot.appendSections([.day(day.day)])
                snapshot.appendItems(day.rows.map(Item.expense), toSection: .day(day.day))
            }
        case .skipped:
            snapshot.appendSections([.skipped])
            snapshot.appendItems(preview.skipped.indices.map(Item.skipped), toSection: .skipped)
        case .plans:
            snapshot.appendSections([.plans])
            snapshot.appendItems(plans.map(Item.plan), toSection: .plans)
        case .people:
            snapshot.appendSections([.people])
            snapshot.appendItems((preview.people ?? []).indices.map(Item.person), toSection: .people)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    private func content(for item: Item) -> UIContentConfiguration {
        switch item {
        case .expense(let index):
            let row = preview.rows[index]
            return UIHostingConfiguration { ImportExpenseRow(row: row, detail: detail(for: row)) }
        case .skipped(let index):
            let skipped = preview.skipped[index]
            return UIHostingConfiguration { ImportSkippedRow(skipped: skipped) }
        case .plan(let index):
            let entry = preview.plans[index]
            return UIHostingConfiguration { ImportPlanRow(plan: entry.value, row: entry.row) }
        case .person(let index):
            let person = preview.people?[index]
            return UIHostingConfiguration {
                if let person { ImportPersonRow(person: person, name: name(person.name)) }
            }
        }
    }

    private func isMe(_ name: String) -> Bool { myName.map { !$0.isEmpty && $0 == name } ?? false }

    private func name(_ name: String) -> String { isMe(name) ? String(localized: "You") : name }

    // "<payer> paid · <how it is split>".
    private func detail(for row: ImportPreview.Row) -> String {
        let paid = isMe(row.payer) ? String(localized: "You paid") : String(localized: "\(row.payer) paid")
        let split: String?
        if !row.isEven {
            split = String(localized: "custom split")
        } else if row.consumers == [row.payer] {
            split = isMe(row.payer) ? String(localized: "just you") : String(localized: "just them")
        } else if row.consumers.count == 2, let other = row.consumers.first(where: { $0 != row.payer }), row.consumers.contains(row.payer) {
            split = isMe(other) ? String(localized: "split with you") : String(localized: "split with \(other)")
        } else if row.consumers.isEmpty {
            split = nil
        } else {
            split = String(localized: "split evenly among \(row.consumers.count)")
        }
        return [paid, split].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct ImportDayHeader: View {
    var day: String?
    var rows: [ImportPreview.Row]
    var settlement: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(label).foregroundStyle(Color(uiColor: .label))
            Spacer(minLength: 0)
            Text(summary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private var label: String {
        guard let day, let components = LocalClock.day(day), let date = Calendar.current.date(from: components) else {
            return day ?? String(localized: "No date")
        }
        return ExpenseDates.day(date, weekday: true)
    }

    // The day's total only when every row is already in the settlement currency; anything else would be a guess.
    private var summary: String {
        let count = String(localized: "\(rows.count) expenses")
        guard rows.allSatisfy({ $0.amount.currency == settlement }) else { return count }
        let total = Money(minor: rows.reduce(0) { $0 + $1.amount.minor }, currency: settlement)
        return "\(count) · \(total.formatted)"
    }
}

private struct ImportExpenseRow: View {
    var row: ImportPreview.Row
    var detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: CategoryStyle.symbol(for: row.category, merchant: row.merchant), color: Color(uiColor: CategoryStyle.color(for: row.category)))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.merchant).font(.body.weight(.medium)).lineLimit(1)
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.xs)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.amount.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                if let number = row.row {
                    Text("Row \(number)").font(.caption2).monospacedDigit().foregroundStyle(.tertiary)
                }
            }
            .fixedSize()
        }
    }
}

private struct ImportSkippedRow: View {
    var skipped: ImportProposal.Skipped

    var body: some View {
        // The reason leads and the row tag trails, as on the expense rows, so reasons line up whatever the row number.
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(skipped.reason).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            Text("Row \(skipped.row)").font(.caption2).monospacedDigit().foregroundStyle(.tertiary).fixedSize()
        }
    }
}

private struct ImportPlanRow: View {
    var plan: PlanProposal.Item
    var row: Int?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: PlanStyle.symbol(for: plan.kind), color: .primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.title).font(.body.weight(.medium)).lineLimit(1)
                if let when {
                    Text(verbatim: when).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: Spacing.xs)
            if let row {
                Text("Row \(row)").font(.caption2).monospacedDigit().foregroundStyle(.tertiary).fixedSize()
            }
        }
    }

    private var when: String? {
        let day = plan.startDate.map { value in
            LocalClock.day(value).flatMap { Calendar.current.date(from: $0) }.map { ExpenseDates.day($0, weekday: true) } ?? value
        }
        let parts = [day, plan.startTime].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

private struct ImportPersonRow: View {
    var person: ImportPreview.Person
    var name: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body.weight(.medium)).lineLimit(1)
                // One amount a line: both must stay readable, they are what an AA sheet is checked by.
                Group {
                    Text("Paid \(person.paid.formatted)")
                    Text("Share \(person.share.formatted)")
                }
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.xs)
            Text(balance).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(color).fixedSize()
        }
    }

    private var balance: String {
        let net = person.net
        let magnitude = Money(minor: abs(net.minor), currency: net.currency).formatted
        return net.minor > 0 ? "+\(magnitude)" : net.minor < 0 ? "−\(magnitude)" : magnitude
    }

    private var color: Color {
        person.net.minor > 0 ? .matcha : person.net.minor < 0 ? .accentColor : .secondary
    }
}
