import SwiftUI
import UIKit

final class FootprintInsightsListViewController: UICollectionViewController {
    struct Row: Hashable {
        var id: String
        var title: String
        var subtitle: String?
        var value: String
        var symbol: String?
        var color: Color = .accentColor
        var target: Target?
    }

    enum Target: Hashable {
        case day(String)
        case country(String)
    }

    private let rows: [Row]
    private let footer: String?
    private let open: (Target) -> UIViewController?
    private var dataSource: UICollectionViewDiffableDataSource<Int, Row>!

    init(title: String, rows: [Row], footer: String? = nil, open: @escaping (Target) -> UIViewController? = { _ in nil }) {
        self.rows = rows
        self.footer = footer
        self.open = open
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        self.title = title
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .pageBackground
        configuration.footerMode = footer == nil ? .none : .supplementary
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView.backgroundColor = .pageBackground
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, row in
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.listCell().updated(for: state)
                if row.target == nil || (!state.isHighlighted && !state.isSelected) { background.backgroundColor = .cardBackground }
                cell.backgroundConfiguration = background
            }
            cell.contentConfiguration = UIHostingConfiguration {
                if let symbol = row.symbol {
                    TileRow(row.title, subtitle: row.subtitle, symbol: symbol, color: row.color, chevron: row.target != nil) { Text(row.value).monospacedDigit() }
                } else {
                    TileRow(title: row.title, subtitle: row.subtitle, chevron: row.target != nil, leading: { EmptyView() }) { Text(row.value).monospacedDigit() }
                }
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, row in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: row)
        }
        let caption = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [footer] cell, _, _ in
            var configuration = UIListContentConfiguration.footer()
            configuration.text = footer
            cell.contentConfiguration = configuration
        }
        dataSource.supplementaryViewProvider = { view, _, indexPath in view.dequeueConfiguredReusableSupplementary(using: caption, for: indexPath) }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        snapshot.appendSections([0])
        snapshot.appendItems(rows)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath)?.target != nil
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let target = dataSource.itemIdentifier(for: indexPath)?.target, let next = open(target), let navigationController else {
            collectionView.deselectItem(at: indexPath, animated: true)
            return
        }
        navigationController.pushViewController(next, animated: true)
    }
}
