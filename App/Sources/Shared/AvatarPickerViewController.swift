import SwiftUI
import UIKit

final class AvatarPickerViewController: UICollectionViewController, UICollectionViewDelegateFlowLayout {
    private let name: String
    private let selection: String?
    private let onPick: (String?) -> Void
    private let groups: [(title: String, items: [(key: String?, label: String)])] = [
        ("", [(nil, String(localized: "Initial"))]),
    ] + Avatars.groups.map { group in (group.title, group.items.map { ($0.key, $0.value) }) }

    private lazy var cell = UICollectionView.CellRegistration<UICollectionViewCell, IndexPath> { [unowned self] cell, _, indexPath in
        let item = groups[indexPath.section].items[indexPath.item]
        cell.contentConfiguration = UIHostingConfiguration {
            AvatarView(name: name, avatar: item.key, size: 64)
                .padding(Spacing.xs)
                .overlay(Circle().stroke(Color.accentColor, lineWidth: 2.5).opacity(item.key == selection ? 1 : 0))
        }.margins(.all, 0)
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = item.label
        cell.accessibilityTraits = item.key == selection ? [.button, .selected] : .button
        cell.accessibilityIdentifier = "avatar-option-" + (item.key ?? "initial")
    }

    private let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }

    init(name: String, selection: String?, onPick: @escaping (String?) -> Void) {
        self.name = name
        self.selection = selection
        self.onPick = onPick
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 72, height: 72)
        layout.minimumInteritemSpacing = Spacing.l
        layout.minimumLineSpacing = Spacing.l
        layout.sectionInset = UIEdgeInsets(top: Spacing.s, left: Spacing.l, bottom: Spacing.l, right: Spacing.l)
        super.init(collectionViewLayout: layout)
        title = String(localized: "Choose Avatar")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        // UIKit requires registration before it requests the first cell.
        _ = cell
        collectionView.backgroundColor = .pageBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Close")
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "avatar-close"
    }

    override func numberOfSections(in collectionView: UICollectionView) -> Int { groups.count }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { groups[section].items.count }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: indexPath)
    }

    override func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        var content = UIListContentConfiguration.header()
        content.text = groups[indexPath.section].title
        view.contentConfiguration = content
        return view
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize {
        CGSize(width: collectionView.bounds.width, height: section == 0 ? 0 : UIFont.preferredFont(forTextStyle: .headline).lineHeight + Spacing.l)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onPick(groups[indexPath.section].items[indexPath.item].key)
        dismiss(animated: true)
    }

    static func present(from presenter: UIViewController, name: String, selection: String?, onPick: @escaping (String?) -> Void) {
        let picker = AvatarPickerViewController(name: name, selection: selection, onPick: onPick)
        let navigation = UINavigationController(rootViewController: picker)
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        presenter.present(navigation, animated: true)
    }
}
