import SwiftUI
import UIKit

final class FootprintInsightsListViewController: UIViewController, UICollectionViewDelegate {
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
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Row>!

    init(title: String, rows: [Row], footer: String? = nil, open: @escaping (Target) -> UIViewController? = { _ in nil }) {
        self.rows = rows
        self.footer = footer
        self.open = open
        super.init(nibName: nil, bundle: nil)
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
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        view.addSubview(collectionView)
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, row in
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = .cardBackground
            cell.backgroundConfiguration = background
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

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath)?.target != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let target = dataSource.itemIdentifier(for: indexPath)?.target, let next = open(target) else { return }
        navigationController?.pushViewController(next, animated: true)
    }
}
