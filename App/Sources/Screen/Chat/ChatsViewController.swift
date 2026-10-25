import GRDB
import LedgerPersistence
import SwiftUI
import UIKit

final class ChatsViewController: UICollectionViewController {
    private var chats: [RecentConversation] = []
    private var observation: AnyDatabaseCancellable?
    private let cell = UICollectionView.CellRegistration<UICollectionViewListCell, RecentConversation> { cell, _, chat in
        cell.contentConfiguration = UIHostingConfiguration { ChatsRow(chat: chat) }
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listCell().updated(for: state)
            if !state.isHighlighted && !state.isSelected { background.backgroundColor = .cardBackground }
            cell.backgroundConfiguration = background
        }
        cell.accessibilityIdentifier = "chats-row"
    }
    private let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { view, _, _ in
        var content = UIListContentConfiguration.footer()
        content.text = String(localized: "Each trip and ledger keeps one chat.")
        view.contentConfiguration = content
    }

    init() {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .pageBackground
        configuration.footerMode = .supplementary
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: configuration))
        title = String(localized: "Chats")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        observation = AppServices.store.observeRecentConversations(source: .local, limit: 200).start(
            in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }, onChange: { [weak self] chats in
                guard let self else { return }
                self.chats = chats
                collectionView.reloadData()
                setNeedsUpdateContentUnavailableConfiguration()
            })
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard chats.isEmpty else { return contentUnavailableConfiguration = nil }
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = MusubiIcon.uiImage(for: "bubble.left.and.text.bubble.right")
        empty.text = String(localized: "No chats yet")
        contentUnavailableConfiguration = empty
    }

    override func numberOfSections(in collectionView: UICollectionView) -> Int { chats.isEmpty ? 0 : 1 }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { chats.count }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: chats[indexPath.item])
    }

    override func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                                 at indexPath: IndexPath) -> UICollectionReusableView {
        collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let chat = try? ChatViewController(scope: chats[indexPath.item].scope), let navigationController else {
            collectionView.deselectItem(at: indexPath, animated: true)
            return
        }
        navigationController.pushViewController(chat, animated: true)
    }
}

private struct ChatsRow: View {
    let chat: RecentConversation

    var body: some View {
        HStack(spacing: Spacing.m) {
            ChatsRowIcon(chat: chat).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(chat.name).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: Spacing.s)
                    Text(chat.time).font(.footnote).foregroundStyle(.secondary)
                }
                Text(chat.preview).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

private struct ChatsRowIcon: View {
    let chat: RecentConversation

    var body: some View {
        if chat.ledger != nil, let cover = chat.icon(side: 32) {
            Image(uiImage: cover)
        } else {
            MusubiIcon(symbol: "sparkles")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
        }
    }
}
