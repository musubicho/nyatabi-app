import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

final class DebugGroupAgentGalleryController: UIViewController {
    private enum Item: Hashable {
        case caption(String)
        case row(EntityID)
        case typing
        case suggestion(GroupSuggestion.Intent, asking: Bool)
        case card(Int)
    }

    private var rows: [EntityID: GroupRow] = [:]
    private var items: [Item] = []
    private var cards: [DebugGroupAgentCards.Sample] = []
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Group Chat · Musubi"
        navigationItem.largeTitleDisplayMode = .never
        makeSample()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .pageBackground
        let list = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        list.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        list.allowsSelection = false
        list.accessibilityIdentifier = "group-agent-gallery"
        view.addSubview(list)
        let caption = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, text in
            var content = UIListContentConfiguration.header()
            content.text = text
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
        }
        let bubble = UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> { [rows] cell, _, id in
            guard let row = rows[id] else { return }
            cell.contentConfiguration = UIHostingConfiguration { GroupBubble(row: row) }.margins(.horizontal, Spacing.l).margins(.vertical, 3)
            cell.backgroundConfiguration = .clear()
        }
        let typing = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            cell.contentConfiguration = GroupAgentTypingConfiguration()
            cell.backgroundConfiguration = .clear()
        }
        let suggestion = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            guard case let .suggestion(intent, asking) = item else { return }
            cell.contentConfiguration = GroupSuggestionConfiguration(intent: intent, asking: asking)
            cell.backgroundConfiguration = .clear()
        }
        let card = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { [cards] cell, _, index in
            cell.contentConfiguration = cards[index].configuration
            cell.backgroundConfiguration = .clear()
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: list) { list, indexPath, item in
            switch item {
            case let .card(index): list.dequeueConfiguredReusableCell(using: card, for: indexPath, item: index)
            case let .caption(text): list.dequeueConfiguredReusableCell(using: caption, for: indexPath, item: text)
            case let .row(id): list.dequeueConfiguredReusableCell(using: bubble, for: indexPath, item: id)
            case .typing: list.dequeueConfiguredReusableCell(using: typing, for: indexPath, item: item)
            case .suggestion: list.dequeueConfiguredReusableCell(using: suggestion, for: indexPath, item: item)
            }
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func makeSample() {
        let ledgerId = EntityID(rawValue: 9_200_000)
        let me = GroupIdentity(deviceId: EntityID(rawValue: 9_200_001), userId: "catalog-me")
        let named = [("me", "innei", "neko"), ("shiro", "百合", "shiba"), ("mika", "Mika", "kitsune")]
        let participants = named.enumerated().map { index, person in
            Participant(id: EntityID(rawValue: 9_200_100 + Int64(index)), ledgerId: ledgerId, name: person.1, avatar: person.2, createdAt: .now, updatedAt: .now,
                        version: 1, createdBy: me.deviceId, updatedBy: me.deviceId)
        }
        let ids = Dictionary(uniqueKeysWithValues: zip(named.map(\.0), participants.map(\.id.description)))
        let people = GroupPeople(participants: Dictionary(uniqueKeysWithValues: participants.map { ($0.id.description, $0) }), me: ids["me"])
        let agent = GroupMessage.agentParticipantId
        let mention = "@" + GroupPeople.agentName

        func message(_ ordinal: Int64, _ from: String, _ body: String, mentions: [String] = [], invokedBy: String? = nil, points: Int = 12,
                     trigger: Int64 = 0, card: GroupAgentCard? = nil) -> GroupMessage {
            let sender = from == agent ? agent : ids[from] ?? from
            return GroupMessage(id: EntityID(rawValue: 9_200_200 + ordinal), ledgerId: ledgerId, ordinal: ordinal, seq: ordinal,
                                senderUserId: from == agent ? nil : from == "me" ? me.userId : "catalog-\(from)",
                                senderDeviceId: from == "me" ? me.deviceId : EntityID(rawValue: from == agent ? 0 : 9_200_300 + ordinal),
                                senderParticipantId: sender, senderName: "server name", kind: card == nil ? .text : .agentCard, body: body,
                                mentions: mentions, replyTo: nil, images: [], reactions: [:], createdAt: .now, editedAt: nil, deletedAt: nil,
                                agent: invokedBy.map { GroupAgentInfo(invokedBy: $0, invokedByUserId: "catalog-\($0)", points: points,
                                                                     triggerId: EntityID(rawValue: 9_200_200 + trigger)) },
                                card: card, cardState: card == nil ? nil : .pending)
        }

        let thread = [
            message(1, "mika", "\(mention) 明天岚山几点出发比较好？", mentions: [agent]),
            message(2, agent, "8:30 前到嵯峨岚山站，先去竹林，人少很多。从酒店坐 JR 约 25 分钟，7:50 出门就够。", invokedBy: ids["mika"], trigger: 1),
            message(3, agent, "回来的路上可以在嵐山站附近吃豆腐料理。", invokedBy: ids["mika"], trigger: 1),
            message(4, "me", "\(mention) Record lunch, ¥6,000 for the four of us", mentions: [agent]),
            message(5, agent, "Here's the expense. Check it and tap Record.", invokedBy: ids["me"], points: 15, trigger: 4),
            message(6, agent, "", invokedBy: ids["me"], points: 15, trigger: 4,
                    card: GroupAgentCard(kind: .proposal, tool: "propose_expense", payload: "{}")),
            message(7, agent, "The invoker left the trip, so only the points show.", invokedBy: "left-the-trip", points: 9, trigger: 99),
        ]
        let trigger = message(8, "me", "昨晚居酒屋一共 ¥18,600，我先付了")
        var previous: GroupRow?
        let built = (thread + [trigger]).map { item in
            var row = GroupRow(message: item, people: people, me: me, quoted: nil)
            row.showsSender = previous.map { $0.mine || $0.sender != row.sender } ?? true
            previous = row
            return row
        }
        for row in GroupRow.invocationRuns(built) { rows[row.id] = row }
        cards = DebugGroupAgentCards.samples()
        if var inThread = cards.first {
            inThread.configuration.showsSender = false
            cards.append(inThread)
        }
        let threadCard = cards.count - 1
        items = [.caption("Replies")] + thread.map { $0.card == nil || threadCard < 0 ? .row($0.id) : .card(threadCard) }
            + [.caption("Thinking"), .typing]
            + [.caption("Suggestion"), .row(trigger.id)]
            + [GroupSuggestion.Intent.expense, .plan, .nearby, .question, .decide].map { .suggestion($0, asking: false) }
            + [.caption("Asking"), .suggestion(.expense, asking: true)]
        items += cards.indices.dropLast().flatMap { [Item.caption(cards[$0].caption), .card($0)] }
    }
}
