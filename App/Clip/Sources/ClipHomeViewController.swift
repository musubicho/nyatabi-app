import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class ClipHomeViewController: UIViewController {
    private enum Section: Hashable { case balance, expenses }
    private enum Item: Hashable { case balance, expense(EntityID) }

    private let ledgerId: EntityID
    private var state: ClipTripState?
    private var observation: AnyDatabaseCancellable?
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: Self.layout())
    private lazy var dataSource = makeDataSource()
    private let addButton = UIButton(configuration: .prominentGlass())
    private let footer = UIView()

    init(ledger: Ledger) {
        ledgerId = ledger.id
        super.init(nibName: nil, bundle: nil)
        title = ledger.name
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: ClipAccount.menu(from: self))
        collectionView.backgroundColor = .clear
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.contentInset.bottom = 96
        collectionView.bottomEdgeEffect.style = .soft
        collectionView.delegate = self
        view.addSubview(collectionView)

        var config = addButton.configuration
        config?.title = String(localized: "Add Expense")
        config?.buttonSize = .large
        config?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = UIFont.preferredFont(.body, weight: .semibold)
            return attributes
        }
        addButton.configuration = config
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.addAction(UIAction { [weak self] _ in self?.addExpense() }, for: .primaryActionTriggered)
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = collectionView
        edge.edge = .bottom
        footer.addInteraction(edge)
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(addButton)
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            addButton.topAnchor.constraint(equalTo: footer.topAnchor, constant: Spacing.m),
            addButton.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            addButton.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            addButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.s),
        ])
        observe()
    }

    private func observe() {
        let ledgerId = ledgerId, actorId = ClipServices.store.actorId
        observation = ValueObservation.tracking { try ClipTripState.fetch($0, ledgerId: ledgerId, actorId: actorId) }
            .removeDuplicates()
            .start(in: ClipServices.store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] state in
                self?.apply(state)
            }
    }

    private func apply(_ state: ClipTripState?) {
        self.state = state
        guard let state else { return }
        title = state.ledger.name
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.balance, .expenses])
        snapshot.appendItems([.balance], toSection: .balance)
        snapshot.appendItems(state.rows.map { .expense($0.id) }, toSection: .expenses)
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: view.window != nil)
    }

    private func addExpense() {
        guard let state, let me = state.me else { return }
        let form = ClipAddExpenseViewController(state: state, me: me)
        present(UINavigationController(rootViewController: form), animated: true)
    }

    private static func layout() -> UICollectionViewLayout {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.backgroundColor = .clear
        config.headerMode = .supplementary
        config.headerTopPadding = Spacing.l
        return UICollectionViewCompositionalLayout.list(using: config)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Section, Item> {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let state = self?.state else { return }
            switch item {
            case .balance:
                cell.contentConfiguration = UIHostingConfiguration { ClipBalanceCard(state: state) }
            case let .expense(id):
                guard let row = state.rows.first(where: { $0.id == id }) else { return }
                cell.contentConfiguration = UIHostingConfiguration { ClipExpenseRow(row: row, share: state.shares[id]) }
            }
            var background = UIBackgroundConfiguration.listCell()
            background.backgroundColor = .cardBackground
            cell.backgroundConfiguration = background
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, indexPath in
            var content = UIListContentConfiguration.header()
            let isExpenses = self?.dataSource.sectionIdentifier(for: indexPath.section) == .expenses
            content.text = isExpenses ? String(localized: "Recent") : nil
            view.contentConfiguration = content
        }
        let source = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        source.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        return source
    }
}

extension ClipHomeViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool { false }
}
