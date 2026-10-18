import CoreLocation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

final class DebugGroupPollGalleryController: UIViewController {
    private struct Sample {
        var caption: String
        var configuration: UIContentConfiguration
    }

    private enum Item: Hashable {
        case caption(Int)
        case card(Int)
    }

    private var samples: [Sample] = []
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init(only prefix: String? = nil) {
        super.init(nibName: nil, bundle: nil)
        title = "Group Chat · Polls"
        navigationItem.largeTitleDisplayMode = .never
        samples = Self.makeSamples().filter { sample in prefix.map(sample.caption.hasPrefix) ?? true }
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
        list.accessibilityIdentifier = "group-poll-gallery"
        view.addSubview(list)
        let caption = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { [samples] cell, _, index in
            var content = UIListContentConfiguration.header()
            content.text = samples[index].caption
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
        }
        let card = UICollectionView.CellRegistration<UICollectionViewListCell, Int> { [samples] cell, _, index in
            cell.contentConfiguration = samples[index].configuration
            cell.backgroundConfiguration = .clear()
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: list) { list, indexPath, item in
            switch item {
            case let .caption(index): list.dequeueConfiguredReusableCell(using: caption, for: indexPath, item: index)
            case let .card(index): list.dequeueConfiguredReusableCell(using: card, for: indexPath, item: index)
            }
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(samples.indices.flatMap { [Item.caption($0), .card($0)] })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-debug-poll-press"), arguments.indices.contains(flag + 1) else { return }
        let parts = arguments[flag + 1].split(separator: ":")
        guard parts.count == 2, let index = Int(parts[0]) else { return }
        let identifier = String(parts[1])
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            let buttons = Self.buttons(in: view).filter { $0.accessibilityIdentifier == identifier }
            guard buttons.indices.contains(index) else { return }
            buttons[index].sendActions(for: .primaryActionTriggered)
        }
    }

    private static func buttons(in view: UIView) -> [UIButton] {
        let sorted = view.subviews.sorted { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }
        return ((view as? UIButton).map { [$0] } ?? []) + sorted.flatMap(buttons(in:))
    }

    static func open(_ id: String, from controller: UIViewController) -> Bool {
        if id.hasPrefix("open-poll-gallery:") {
            let only = String(id.dropFirst("open-poll-gallery:".count))
            controller.navigationController?.pushViewController(DebugGroupPollGalleryController(only: only), animated: true)
            return true
        }
        guard id == "open-poll-composer" else { return false }
        controller.present(UINavigationController(rootViewController: GroupPollComposerViewController(ledgerId: EntityID()) { _ in }), animated: true)
        return true
    }

    private static func makeSamples() -> [Sample] {
        let ledgerId = EntityID(rawValue: 9_400_000)
        let device = EntityID(rawValue: 9_400_001)
        let named = [("me", "innei", "neko"), ("shiro", "百合", "shiba"), ("mika", "Mika", "kitsune")]
        let participants = named.enumerated().map { index, person in
            Participant(id: EntityID(rawValue: 9_400_100 + Int64(index)), ledgerId: ledgerId, name: person.1, avatar: person.2, createdAt: .now, updatedAt: .now,
                        version: 1, createdBy: device, updatedBy: device)
        }
        let ids = Dictionary(uniqueKeysWithValues: zip(named.map(\.0), participants.map(\.id.description)))
        let me = ids["me"] ?? "", shiro = ids["shiro"] ?? "", mika = ids["mika"] ?? ""
        let people = GroupPeople(participants: Dictionary(uniqueKeysWithValues: participants.map { ($0.id.description, $0) }), me: me, claimed: [me, shiro])
        let now = Date()
        var next: Int64 = 9_400_200

        func text(_ id: String, _ title: String, by owner: String = me) -> GroupPoll.Option { .init(id: id, text: title, addedBy: owner) }
        func place(_ id: String, _ placeId: String) -> GroupPoll.Option { .init(id: id, place: .init(provider: "google", placeId: placeId), addedBy: "agent") }
        func poll(_ options: [GroupPoll.Option], votes: [String: [String]] = [:], owner: String = me, multi: Bool = true, status: GroupPoll.Status = .open,
                  winners: [String] = [], proxies: [String: String] = [:]) -> GroupPoll {
            GroupPoll(question: "What should we eat tonight?", multi: multi, closesAt: status == .open ? now.addingTimeInterval(1_800) : now.addingTimeInterval(-60),
                      owner: owner, options: options, votes: votes, proxies: proxies, status: status,
                      result: status == .open ? nil : .init(winners: winners, picked: nil, pickedBy: nil, random: false))
        }
        func sample(_ caption: String, _ poll: GroupPoll, from sender: String = me, places: [String: GroupPlaceDetails.State] = [:], isPro: Bool = true) -> Sample? {
            next += 1
            let agent = sender == GroupMessage.agentParticipantId
            let message = GroupMessage(id: EntityID(rawValue: next), ledgerId: ledgerId, ordinal: next, seq: next, senderUserId: nil, senderDeviceId: device,
                                       senderParticipantId: sender, senderName: "server name", kind: .poll, body: poll.question, mentions: [], replyTo: nil,
                                       images: [], reactions: [:], createdAt: now, editedAt: nil, deletedAt: nil,
                                       agent: agent ? GroupAgentInfo(invokedBy: me, invokedByUserId: "catalog-me", points: 15, triggerId: EntityID(rawValue: next)) : nil,
                                       poll: poll)
            guard let shown = GroupPollPresentation(message: message, people: people, now: now, places: places,
                                                    here: CLLocation(latitude: 35.0094, longitude: 135.7670), isPro: isPro) else { return nil }
            let open = { (url: URL?) in url.map { UIApplication.shared.open($0) } }
            let events = GroupPollEvents(openMap: { id in open(shown.options.first { $0.id == id }?.mapsURL) },
                                         directions: { id in open(shown.options.first { $0.id == id }?.directionsURL) },
                                         route: { id in shown.options.first { $0.id == id }?.point.map { point in
                                             MapsDirections(destination: Place(id: EntityID(), ledgerId: ledgerId, name: point.name ?? "", address: point.address,
                                                                               latitude: point.lat, longitude: point.lng, provider: point.provider ?? "group",
                                                                               providerId: point.providerId, createdAt: now, updatedAt: now))
                                         } })
            let card = GroupPollCardConfiguration(poll: shown, author: agent ? nil : people.name(ofParticipant: sender), events: events)
            let invocation = agent ? GroupRow.Invocation(invoker: "innei", points: 15, triggerId: message.id).footnote : nil
            return Sample(caption: caption, configuration: GroupAgentCardConfiguration(card: card, showsSender: agent, invocation: invocation))
        }

        let dishes = [text("o1", "Ramen"), text("o2", "Yakiniku"), text("o3", "Conveyor-belt sushi", by: shiro)]
        let ramen = GooglePlaceDetails(placeId: "catalog-ramen", name: "Menya Inoichi", type: "Ramen restaurant", latitude: 35.0047, longitude: 135.7631, mapsUrl: nil)
        let sushi = GooglePlaceDetails(placeId: "catalog-sushi", name: "Musashi Sushi", type: "Sushi restaurant", latitude: 35.0089, longitude: 135.7710, mapsUrl: nil)
        let sydneyId = "ChIJN1t_tDeuEmsRUsoyG83frY4"
        let sydney = GooglePlaceDetails(placeId: sydneyId, name: "Google Sydney", type: "Corporate office", latitude: -33.8670522, longitude: 151.1957362, mapsUrl: nil)
        let places: [String: GroupPlaceDetails.State] = ["catalog-ramen": .loaded(ramen), "catalog-sushi": .loaded(sushi), "catalog-gone": .failed]
        let real = [place("o1", sydneyId), text("o2", "Somewhere else")]
        let spots = [place("o1", "catalog-ramen"), place("o2", "catalog-sushi"), place("o3", "catalog-gone")]
        let nishiki = GroupPoint(lat: 35.0050, lng: 135.7649, name: "Nishiki Market", address: "Nakagyo Ward, Kyoto", provider: "apple")
        let pinned = [GroupPoll.Option(id: "o1", text: "Street food", point: nishiki, addedBy: me), text("o2", "Ramen")]
        return [
            sample("Open · nobody voted, you own it (Pro)", poll(dishes)),
            sample("Open · you voted, Shiro's poll", poll(dishes, votes: ["o1": [me, shiro], "o3": [shiro]], owner: shiro), from: shiro),
            sample("Open · single choice, free plan", poll(dishes, votes: ["o2": [shiro]], multi: false), isPro: false),
            sample("Open · you voted for Mika", poll(dishes, votes: ["o1": [me], "o2": [mika]], proxies: [mika: me])),
            sample("Musubi · places, one unavailable", poll(spots, votes: ["o1": [shiro]], owner: me), from: GroupMessage.agentParticipantId, places: places),
            sample("Tied · you pick", poll(dishes, votes: ["o1": [me], "o2": [shiro]], status: .closed, winners: ["o1", "o2"])),
            sample("Tied · waiting for Shiro", poll(dishes, votes: ["o1": [me], "o2": [shiro]], owner: shiro, status: .closed, winners: ["o1", "o2"]), from: shiro),
            sample("Closed · place winner", poll(spots, votes: ["o2": [me, shiro]], status: .closed, winners: ["o2"]), from: GroupMessage.agentParticipantId, places: places),
            sample("Closed · nobody voted", poll(dishes, status: .closed)),
            sample("Apple pin · open", poll(pinned, votes: ["o1": [shiro]])),
            sample("Apple pin · closed winner", poll(pinned, votes: ["o1": [me, shiro]], status: .closed, winners: ["o1"])),
            sample("Maps check · real place with details", poll(real, votes: ["o1": [me, shiro]], status: .closed, winners: ["o1"]),
                   from: GroupMessage.agentParticipantId, places: [sydneyId: .loaded(sydney)]),
            sample("Maps check · real place, details failed", poll(real, votes: ["o1": [me, shiro]], status: .closed, winners: ["o1"]),
                   from: GroupMessage.agentParticipantId, places: [sydneyId: .failed]),
        ].compactMap { $0 }
    }
}
