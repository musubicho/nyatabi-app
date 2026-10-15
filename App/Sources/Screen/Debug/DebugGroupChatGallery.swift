import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct DebugGroupChatGallery: View {
    private let sample = GroupChatSample()
    var onPlace: (GroupPoint) -> Void = { _ in }
    var onBanners: ([(title: String, state: GroupLiveBannerState)]) -> Void = { _ in }

    var body: some View {
        List {
            Section("Conversation") {
                ForEach(sample.conversation, id: \.id) { bubble($0) }
            }
            Section("Pending") {
                ForEach(sample.pending, id: \.id) { bubble($0) }
            }
            Section("Photos") {
                ForEach(sample.photos, id: \.id) { bubble($0) }
            }
            Section("Location") {
                ForEach(sample.locations, id: \.id) { bubble($0) }
            }
            Section("Live Banner") {
                Button("Show Live Banners") { onBanners(sample.banners) }
            }
            Section("Offline") {
                ForEach(sample.conversation.filter { !$0.reactions.isEmpty }, id: \.id) { bubble($0, online: false) }
            }
            Section("Trip Page Row") {
                ForEach(sample.entries, id: \.self) { entry in
                    GroupChatEntryRow(entry: entry) {}
                        .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.l, bottom: Spacing.xs, trailing: Spacing.l))
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            Section {
                ForEach(sample.notices.indices, id: \.self) { index in
                    NoticeContent(notice: sample.notices[index].notice)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 31, style: .continuous))
                        .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.l, bottom: Spacing.xs, trailing: Spacing.l))
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } header: {
                Text("Banner")
            } footer: {
                Text("Static previews. Use Drop to see the real island-drop banner.")
            }
            Section("Notification Avatar") {
                HStack(spacing: Spacing.l) {
                    ForEach(sample.avatars, id: \.name) { person in
                        Image(uiImage: AvatarArtwork.image(name: person.name, avatar: person.avatar))
                            .resizable()
                            .frame(width: 60, height: 60)
                    }
                }
            }
            Section("Drop a Banner") {
                ForEach(sample.notices.indices, id: \.self) { index in
                    Button(sample.notices[index].title) { sample.drop(index) }
                }
                Button("Burst from Two People") { sample.burst() }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .task { sample.fixes.forEach(CompanionLocations.shared.apply) }
    }

    private func bubble(_ row: GroupRow, online: Bool = true) -> some View {
        GroupBubble(row: row, online: online, onLocation: {
            if case let .point(point)? = row.location { onPlace(point) }
        })
            .listRowInsets(EdgeInsets(top: 3, leading: Spacing.l, bottom: 3, trailing: Spacing.l))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

final class DebugGroupChatGalleryController: UIHostingController<DebugGroupChatGallery> {
    init() {
        super.init(rootView: DebugGroupChatGallery())
        rootView.onPlace = { [weak self] point in
            self?.navigationController?.pushViewController(GroupPlaceMapViewController(point: point, ledgerId: EntityID(rawValue: 9_100_000)), animated: true)
        }
        rootView.onBanners = { [weak self] banners in
            self?.navigationController?.pushViewController(DebugLiveBannerController(banners: banners), animated: true)
        }
        title = String(localized: "Group Chat")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

@MainActor
private struct GroupChatSample {
    let ledgerId = EntityID(rawValue: 9_100_000)
    let me = GroupIdentity(deviceId: EntityID(rawValue: 9_100_001), userId: "catalog-me")
    let people: GroupPeople
    let conversation: [GroupRow]
    let pending: [GroupRow]
    let photos: [GroupRow]
    let locations: [GroupRow]
    let fixes: [CompanionUpdate]
    let banners: [(title: String, state: GroupLiveBannerState)]
    let entries = [
        GroupChatEntry(preview: nil, unread: 0),
        GroupChatEntry(preview: "百合: 晚饭想吃烤肉还是拉面？", unread: 3),
        GroupChatEntry(preview: "Mika: 明天集合改到京都站中央口，别走错了，八条口那边在施工", unread: 128),
    ]
    let notices: [(title: String, notice: Toast.Notice)]
    let avatars: [(name: String, avatar: String?)] = [(name: "neko", avatar: "neko"), (name: "百合", avatar: "shiba"), (name: "Taro", avatar: nil), (name: "Mika", avatar: "missing-key")]

    init() {
        let ledgerId = ledgerId
        let me = me
        let directory = Self.pictureDirectory()
        let participants = [("innei", "neko"), ("百合", "shiba"), ("Mika", "kitsune"), ("Taro", nil)].enumerated().map { index, person in
            Participant(id: EntityID(rawValue: 9_100_100 + Int64(index)), ledgerId: ledgerId, name: person.0, avatar: person.1, createdAt: .now, updatedAt: .now,
                        version: 1, createdBy: me.deviceId, updatedBy: me.deviceId)
        }
        let ids = Dictionary(uniqueKeysWithValues: zip(["me", "shiro", "mika", "taro"], participants.map(\.id.description)))
        let people = GroupPeople(participants: Dictionary(uniqueKeysWithValues: participants.map { ($0.id.description, $0) }), me: ids["me"])
        self.people = people

        func message(_ ordinal: Int64, _ from: String, _ body: String, mentions: [String] = [], replyTo: Int64? = nil, images: [GroupImage] = [],
                     reactions: [String: [String]] = [:], edited: Bool = false, recalled: Bool = false) -> GroupMessage {
            GroupMessage(id: EntityID(rawValue: 9_100_200 + ordinal), ledgerId: ledgerId, ordinal: ordinal, seq: ordinal,
                         senderUserId: from == "me" ? me.userId : "catalog-\(from)",
                         senderDeviceId: from == "me" ? me.deviceId : EntityID(rawValue: 9_100_300 + ordinal), senderParticipantId: ids[from] ?? from,
                         senderName: people.participants[ids[from] ?? ""]?.name ?? from, kind: images.isEmpty ? .text : .image, body: body,
                         mentions: mentions.compactMap { ids[$0] }, replyTo: replyTo.map { EntityID(rawValue: 9_100_200 + $0) }, images: images,
                         reactions: reactions.mapValues { $0.compactMap { ids[$0] } }, createdAt: .now,
                         editedAt: edited ? .now : nil, deletedAt: recalled ? .now : nil)
        }

        let thread = [
            message(1, "shiro", "到京都了，先去酒店放行李"),
            message(2, "shiro", "晚饭想吃烤肉还是拉面？"),
            message(3, "mika", "@innei 拉面！上次那家一乘寺的", mentions: ["me"], reactions: ["👍": ["shiro", "me"], "😂": ["taro"]]),
            message(4, "me", "好，我订 7 点，@百合 @Mika 记得带护照", mentions: ["shiro", "mika"], replyTo: 3),
            message(5, "taro", "我晚点到，大概八点", replyTo: 4, reactions: ["🙏": ["me"]], edited: true),
            message(6, "shiro", "这条发错了", recalled: true),
            message(7, "me", "手滑", recalled: true),
            message(8, "mika", String(repeating: "长消息会换行到很多行，", count: 8)),
        ]
        let byId = Dictionary(uniqueKeysWithValues: thread.map { ($0.id, $0) })
        var previous: GroupRow?
        conversation = thread.map { item in
            var row = GroupRow(message: item, people: people, me: me, quoted: item.replyTo.flatMap { byId[$0] })
            row.showsSender = previous.map { $0.recalled || $0.mine || $0.sender != row.sender } ?? true
            previous = row
            return row
        }

        let pictures = ["login-fuji", "login-shanghai-near", "login-cat", "login-promenade-near"].compactMap { Self.picture($0, in: directory) }
        func draft(_ index: Int64, _ body: String, images: Int = 0, state: GroupDraft.State, error: String? = nil) -> GroupRow {
            let draft = GroupDraft(id: EntityID(rawValue: 9_100_400 + index), ledgerId: ledgerId, body: body, mentions: [], replyTo: index == 1 ? thread[1].id : nil,
                                   images: Array(pictures.prefix(images)), participantId: ids["me"] ?? "", senderName: "innei", createdAt: .now,
                                   state: state, error: error)
            return GroupRow(draft: draft, people: people, me: me, directory: directory, quoted: draft.replyTo.flatMap { byId[$0] })
        }
        pending = [
            draft(1, "拉面！", state: .sending),
            draft(2, "", images: 2, state: .uploading),
            draft(3, "网断了这条没发出去", state: .failed, error: "TIMEOUT"),
            draft(4, "", images: 1, state: .failed, error: "STORAGE_FULL"),
            draft(5, "原图太大", images: 1, state: .failed, error: "PAYLOAD_TOO_LARGE"),
            draft(6, "我已经退出这趟旅行了", state: .failed, error: "NOT_MEMBER"),
        ]

        func shot(_ index: Int64, _ from: String, count: Int, body: String = "", deleted: Bool = false, thumbHashOnly: Bool = false) -> GroupRow {
            let images = (0..<count).map { offset in
                let picture = pictures.isEmpty ? nil : pictures[offset % pictures.count]
                return GroupImage(sha256: "catalog-\(index)-\(offset)", thumb: "catalog-thumb-\(index)-\(offset)", thumbhash: picture?.thumbhash ?? "",
                                  width: picture?.width ?? 1200, height: picture?.height ?? 900, deleted: deleted ? true : nil)
            }
            var row = GroupRow(message: message(20 + index, from, body, images: images), people: people, me: me, quoted: nil)
            if !deleted, !thumbHashOnly, !pictures.isEmpty {
                row.pictures = (0..<count).map { .local(pictures[$0 % pictures.count], directory: directory) }
            }
            return row
        }
        photos = [
            shot(1, "shiro", count: 1, body: "酒店窗外"),
            shot(2, "me", count: 2),
            shot(3, "mika", count: 3, body: "今天的晚霞"),
            shot(4, "me", count: 4),
            shot(5, "taro", count: 1, deleted: true),
            shot(6, "shiro", count: 2, deleted: true),
            shot(7, "mika", count: 1, body: "Thumbnail still on its way", thumbHashOnly: true),
            shot(8, "taro", count: 3, thumbHashOnly: true),
        ]

        (locations, fixes, banners) = DebugGroupLocationSample.make(ledgerId: ledgerId, me: me, people: people, ids: ids)

        func notice(_ from: String, _ body: String, photos: Int = 0, mentioned: Bool = false) -> Toast.Notice {
            let person = people.participants[ids[from] ?? ""]
            return Toast.Notice(key: "catalog-\(from)-\(photos)-\(mentioned)", sender: .init(name: person?.name ?? from, avatar: person?.avatar), place: "京都五日",
                                body: body, photos: photos, mentioned: mentioned, open: {})
        }
        var withThumbnail = notice("shiro", "酒店窗外", photos: 3)
        withThumbnail.thumbnail = Self.thumbnail(in: directory)
        var musubi = notice("shiro", "8:30 前到嵯峨岚山站，先去竹林，人少很多。")
        musubi.sender = .init(name: GroupPeople.agentName, avatar: nil, isAgent: true)
        var burst = notice("shiro", "我也到了")
        burst = burst.merged(with: notice("mika", "我在门口"))
        notices = [
            ("Text", notice("shiro", "晚饭想吃烤肉还是拉面？")),
            ("Long Text", notice("mika", String(repeating: "明天集合改到京都站中央口，", count: 4))),
            ("Mention", notice("mika", "@innei 拉面！", mentioned: true)),
            ("One Photo", notice("taro", "", photos: 1)),
            ("Photos with Text", withThumbnail),
            ("No Avatar", notice("taro", "我晚点到")),
            ("Merged", burst),
            ("Musubi", musubi),
        ]
    }

    func drop(_ index: Int) {
        var notice = notices[index].notice
        notice.count = 1
        notice.previous = nil
        notice.thumbnail = nil
        Toast.notify(notice)
        guard notice.photos > 0, let image = Self.thumbnail(in: Self.pictureDirectory()) else { return }
        let key = notice.key
        Task {
            try? await Task.sleep(for: .milliseconds(800))
            Toast.updateNotice(key: key, thumbnail: image)
        }
    }

    func burst() {
        let senders = [("百合", "shiba", "我也到了"), ("Mika", "kitsune", "我在门口"), ("百合", "shiba", "看到你们了")]
        Task {
            for (name, avatar, body) in senders {
                Toast.notify(Toast.Notice(key: "catalog-burst", sender: .init(name: name, avatar: avatar), place: "京都五日", body: body, open: {}))
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    private static func thumbnail(in directory: URL) -> UIImage? {
        let image = UIImage(contentsOfFile: directory.appending(path: "login-fuji.jpg").path)
        return image.map { $0.preparingThumbnail(of: CGSize(width: 126, height: 126)) ?? $0 }
    }

    private static func pictureDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "GroupChatCatalog/Photos")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func picture(_ asset: String, in directory: URL) -> GroupDraftImage? {
        let file = "\(asset).jpg"
        let thumbFile = "\(asset).thumb.jpg"
        let url = directory.appending(path: file)
        guard let image = UIImage(named: asset) else { return nil }
        if !FileManager.default.fileExists(atPath: url.path) {
            let format = UIGraphicsImageRendererFormat(for: UITraitCollection(userInterfaceStyle: .light))
            format.opaque = true
            let photo = UIGraphicsImageRenderer(size: image.size, format: format).image { context in
                UIColor(red: 0.84, green: 0.91, blue: 0.95, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: image.size))
                image.draw(at: .zero)
            }
            try? photo.jpegData(compressionQuality: 0.8)?.write(to: url)
        }
        guard let jpeg = try? Data(contentsOf: url), let variants = ImageVariants.make(original: jpeg) else { return nil }
        try? variants.thumbnail.write(to: directory.appending(path: thumbFile))
        return GroupDraftImage(sha256: asset, thumb: "\(asset)-thumb", thumbhash: variants.thumbhash, width: variants.width, height: variants.height,
                               file: file, thumbFile: thumbFile)
    }
}
