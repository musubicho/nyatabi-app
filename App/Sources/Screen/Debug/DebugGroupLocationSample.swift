import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor
enum DebugGroupLocationSample {
    static func make(ledgerId: EntityID, me: GroupIdentity, people: GroupPeople, ids: [String: String])
        -> (rows: [GroupRow], fixes: [CompanionUpdate], banners: [(title: String, state: GroupLiveBannerState)]) {
        let now = Date()
        var fixes: [CompanionUpdate] = []

        func message(_ ordinal: Int64, _ from: String, _ location: GroupLocation, recalled: Bool = false) -> GroupMessage {
            let kind: GroupMessage.Kind = if case .live = location { .liveLocation } else { .location }
            return GroupMessage(id: EntityID(rawValue: 9_100_500 + ordinal), ledgerId: ledgerId, ordinal: 50 + ordinal, seq: 50 + ordinal,
                                senderUserId: from == "me" ? me.userId : "catalog-\(from)",
                                senderDeviceId: from == "me" ? me.deviceId : EntityID(rawValue: 9_100_600 + ordinal), senderParticipantId: ids[from] ?? from,
                                senderName: people.participants[ids[from] ?? ""]?.name ?? from, kind: kind, body: "", mentions: [], replyTo: nil, images: [],
                                reactions: [:], createdAt: now, editedAt: nil, deletedAt: recalled ? now : nil, location: recalled && kind == .location ? nil : location)
        }

        func live(_ ordinal: Int64, _ from: String, started: TimeInterval, expires: TimeInterval, stopped: TimeInterval? = nil,
                  fix: (lat: Double, lng: Double, ago: TimeInterval)?) -> GroupMessage {
            let row = message(ordinal, from, .live(GroupLive(startedAt: now.addingTimeInterval(started), expiresAt: now.addingTimeInterval(expires),
                                                              stoppedAt: stopped.map(now.addingTimeInterval))))
            if let fix {
                fixes.append(CompanionUpdate(ledgerId: ledgerId, deviceId: row.senderDeviceId,
                                             fix: CompanionFix(latitude: fix.lat, longitude: fix.lng, accuracy: 10, at: now.addingTimeInterval(-fix.ago), live: true)))
            }
            return row
        }

        let messages = [
            message(1, "shiro", .point(GroupPoint(lat: 34.96714, lng: 135.77267, name: "伏見稲荷大社", address: "京都府京都市伏見区深草藪之内町68",
                                                  providerId: "catalog-inari", provider: "apple"))),
            message(2, "me", .point(GroupPoint(lat: 35.01163, lng: 135.76809, accuracy: 12))),
            live(3, "mika", started: -48 * 60, expires: 72 * 60, fix: (35.00366, 135.77880, 20)),
            live(4, "taro", started: -30 * 60, expires: 15 * 60, fix: (34.98580, 135.75880, 6 * 60)),
            live(5, "me", started: -5 * 60, expires: 55 * 60, fix: nil),
            live(6, "shiro", started: -70 * 60, expires: 50 * 60, stopped: -10 * 60, fix: (34.99490, 135.78500, 11 * 60)),
            message(7, "mika", .point(GroupPoint(lat: 35.0, lng: 135.7)), recalled: true),
        ]
        let draft = GroupDraft(id: EntityID(rawValue: 9_100_590), ledgerId: ledgerId, body: "", mentions: [], replyTo: nil, images: [],
                               participantId: ids["me"] ?? "", senderName: "innei", createdAt: now, state: .sending, kind: .location,
                               location: .point(GroupPoint(lat: 35.00393, lng: 135.77510, name: "Gion Shijo")))
        var previous: GroupRow?
        var rows = messages.map { item in
            var row = GroupRow(message: item, people: people, me: me, quoted: nil)
            row.showsSender = previous.map { $0.recalled || $0.mine || $0.sender != row.sender } ?? true
            previous = row
            return row
        }
        rows.append(GroupRow(draft: draft, people: people, me: me, directory: FileManager.default.temporaryDirectory, quoted: nil))
        let lives = messages.filter { $0.kind == .liveLocation }
        let banners: [(String, [GroupMessage])] = [
            ("Others and Me", lives),
            ("Others Only", lives.filter { !$0.isMine(me) }),
            ("Only Me", lives.filter { $0.isMine(me) }),
            ("One Person", lives.filter { $0.senderParticipantId == ids["mika"] }),
        ]
        return (rows, fixes, banners.compactMap { title, rows in
            GroupLiveBannerState(messages: rows, people: people, me: me, now: now).map { (title, $0) }
        })
    }
}

final class DebugLiveBannerController: UIViewController {
    private let banners: [(title: String, state: GroupLiveBannerState)]

    init(banners: [(title: String, state: GroupLiveBannerState)]) {
        self.banners = banners
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Live Banner")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Spacing.s
        let variants = banners.map { ($0.title, $0.state, true) } + (banners.first.map { [("Offline", $0.state, false)] } ?? [])
        for (title, state, online) in variants {
            let caption = UILabel()
            caption.text = title
            caption.font = .preferredFont(forTextStyle: .caption1)
            caption.textColor = .secondaryLabel
            let banner = GroupLiveBanner()
            banner.attach(to: self)
            banner.configure(state, online: online)
            stack.addArrangedSubview(caption)
            stack.addArrangedSubview(banner)
            stack.setCustomSpacing(Spacing.l, after: banner)
        }
        let scroll = UIScrollView()
        scroll.addSubview(stack)
        view.addSubview(scroll)
        for item in [scroll, stack] { item.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Spacing.xs),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Spacing.l),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: Spacing.m),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -Spacing.m),
        ])
    }
}
