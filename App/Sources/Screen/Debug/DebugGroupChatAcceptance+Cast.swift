import CryptoKit
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension GroupChatAcceptance {
    enum Person: CaseIterable {
        case me, shiro, mika, taro, musubi

        var name: String {
            switch self {
            case .me: "innei"
            case .shiro: "Shiro"
            case .mika: "Mika"
            case .taro: "Taro"
            case .musubi: GroupPeople.agentName
            }
        }

        var avatar: String? {
            switch self {
            case .me: "neko"
            case .shiro: "shiba"
            case .mika: "kitsune"
            case .taro, .musubi: nil
            }
        }

        var device: EntityID {
            switch self {
            case .me: AppServices.actorId
            case .shiro: EntityID(rawValue: 7_700_001)
            case .mika: EntityID(rawValue: 7_700_002)
            case .taro: EntityID(rawValue: 7_700_003)
            case .musubi: EntityID(rawValue: 0)
            }
        }
    }

    struct Message {
        var from: Person
        var body = ""
        var minutesAgo: Double
        var mentions: [Person] = []
        var replyTo: Int?
        var images: [GroupImage] = []
        var reactions: [String: [Person]] = [:]
        var edited = false
        var recalled = false
        var location: GroupLocation?
        var invokedBy: Person?
        var trigger: Int?
        var card: GroupAgentCard?
        var cardState: GroupCardState?
    }

    // One trip ledger per scenario in the sample dataset, rebuilt on every open so a scenario always starts the same.
    @MainActor
    final class Cast {
        let ledger: Ledger
        let me: GroupIdentity
        private(set) var ids: [Person: String] = [:]
        private(set) var messages: [GroupMessage] = []
        let now = Date()

        init(title: String, me: GroupIdentity) throws {
            let store = AppServices.store
            let name = "UI · \(title)"
            let stale = try store.writer.read { try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchAll($0) }
            for old in stale {
                try store.deleteLedger(id: old.id)
                try AppServices.groupStore.forget(ledgerId: old.id)
            }
            let calendar = Calendar.current
            let start = calendar.date(byAdding: .day, value: -2, to: now) ?? now
            let end = calendar.date(byAdding: .day, value: 3, to: now) ?? now
            let day = { (date: Date) in date.formatted(.iso8601.year().month().day()) }
            let created = try store.createLedger(name: name, currency: "JPY", startsOn: day(start), endsOn: day(end),
                                                 members: [Person.shiro, .mika, .taro].map(\.name), myName: Person.me.name)
            ledger = created.ledger
            self.me = me
            try store.markShared(ledgerId: ledger.id)
            try store.markGroupShared(ledgerId: ledger.id)
            let participants = try store.participants(ledgerId: ledger.id)
            let actorId = store.actorId
            try store.writer.write { db in
                for person in Person.allCases where person != .musubi {
                    guard let participant = participants.first(where: { $0.name == person.name }) else { continue }
                    ids[person] = participant.id.description
                    try db.execute(sql: "UPDATE participant SET avatar = ? WHERE id = ?", arguments: [person.avatar, participant.id.description])
                    guard person != .me else { continue }
                    try Member(id: EntityID(), ledgerId: ledger.id, participantId: participant.id, actorId: person.device, role: .editor,
                               createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId).insert(db)
                }
            }
            ids[.musubi] = GroupMessage.agentParticipantId
        }

        func id(_ person: Person) -> String { ids[person] ?? person.name }

        // `replyTo` and `trigger` are indexes into every message posted so far, this batch included.
        @discardableResult
        func post(_ items: [Message]) throws -> [GroupMessage] {
            let previous = Int64(messages.count)
            var all = messages
            for item in items {
                let ordinal = Int64(all.count) + 1
                let date = now.addingTimeInterval(-item.minutesAgo * 60)
                let kind: GroupMessage.Kind = if item.card != nil { .agentCard } else if case .live = item.location { .liveLocation }
                    else if item.location != nil { .location } else if !item.images.isEmpty { .image } else { .text }
                let agent = item.invokedBy.map { invoker in
                    GroupAgentInfo(invokedBy: id(invoker), invokedByUserId: invoker == .me ? me.userId ?? "" : "ui-\(invoker.name)", points: 15,
                                   triggerId: item.trigger.map { all[$0].id } ?? all.last?.id ?? EntityID())
                }
                all.append(GroupMessage(
                    id: EntityID(), ledgerId: ledger.id, ordinal: ordinal, seq: ordinal,
                    senderUserId: item.from == .me ? me.userId : item.from == .musubi ? nil : "ui-\(item.from.name)",
                    senderDeviceId: item.from == .me ? me.deviceId : item.from.device, senderParticipantId: id(item.from),
                    senderName: item.from.name, kind: kind, body: item.body, mentions: item.mentions.map(id),
                    replyTo: item.replyTo.map { all[$0].id }, images: item.images,
                    reactions: item.reactions.mapValues { $0.map(id) }, createdAt: date,
                    editedAt: item.edited ? date.addingTimeInterval(60) : nil, deletedAt: item.recalled ? date.addingTimeInterval(30) : nil,
                    location: item.location, agent: agent,
                    card: item.card, cardState: item.card == nil ? nil : item.cardState ?? .pending,
                    resolvedBy: item.cardState.map { _ in id(item.invokedBy ?? .me) }))
            }
            let built = Array(all.dropFirst(messages.count))
            _ = try AppServices.groupStore.apply(ledgerId: ledger.id, prevSeq: previous, messages: built)
            messages = all
            return built
        }

        func draft(_ body: String = "", images: [GroupDraftImage] = [], secondsAgo: Double = 0, failure: String? = nil,
                   location: GroupLocation? = nil) throws {
            let draft = GroupDraft(id: EntityID(), ledgerId: ledger.id, body: body, mentions: [], replyTo: nil, images: images,
                                   participantId: id(.me), senderName: Person.me.name, createdAt: now.addingTimeInterval(-secondsAgo),
                                   kind: location == nil ? .text : .location, location: location)
            try AppServices.groupStore.enqueue(draft)
            try AppServices.groupStore.setDraft(draft.id, state: failure == nil ? .uploading : .failed, error: failure)
        }

        func leave() throws {
            let actorId = AppServices.store.actorId
            try AppServices.store.writer.write { db in
                try db.execute(sql: "DELETE FROM member WHERE ledgerId = ? AND actorId = ?", arguments: [ledger.id.description, actorId.description])
            }
        }
    }
}

extension GroupChatAcceptance {
    enum Picture: String {
        case fuji = "login-fuji", cat = "login-cat", city = "login-shanghai-near", promenade = "login-promenade-near"

        func jpeg(size: CGSize) -> Data? {
            guard let image = UIImage(named: rawValue) else { return nil }
            let format = UIGraphicsImageRendererFormat(for: UITraitCollection(userInterfaceStyle: .light))
            format.opaque = true
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { context in
                UIColor(red: 0.84, green: 0.91, blue: 0.95, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let scale = min(size.width / image.size.width, size.height / image.size.height)
                let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (size.width - drawn.width) / 2, y: size.height - drawn.height, width: drawn.width, height: drawn.height))
            }
        }

        static let landscape = CGSize(width: 1200, height: 900)
        static let portrait = CGSize(width: 900, height: 1200)

        @MainActor
        func remote(_ ledgerId: EntityID, size: CGSize = landscape, cached: Bool = true, deleted: Bool = false) -> GroupImage? {
            guard let jpeg = jpeg(size: size), let variants = ImageVariants.make(original: jpeg) else { return nil }
            let sha = "ui-\(rawValue)-\(Int(size.width))x\(Int(size.height))-\(cached)"
            guard cached, !deleted else {
                return GroupImage(sha256: sha, thumb: sha + "-thumb", thumbhash: variants.thumbhash, width: variants.width, height: variants.height,
                                  deleted: deleted ? true : nil)
            }
            let image = GroupImage(sha256: Self.hash(jpeg), thumb: Self.hash(variants.thumbnail), thumbhash: variants.thumbhash,
                                   width: variants.width, height: variants.height)
            let store = AppServices.store, owner = AppServices.photoOwner
            try? store.rememberGroupPhoto(owner: owner, ledgerId: ledgerId, image: image, at: Date(), restoringDeleted: true)
            try? store.saveGroupPhotoFile(owner: owner, ledgerId: ledgerId, sha256: image.sha256, data: jpeg)
            try? store.saveGroupPhotoFile(owner: owner, ledgerId: ledgerId, sha256: image.thumb, data: variants.thumbnail)
            return image
        }

        private static func hash(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        func local(size: CGSize = landscape) throws -> GroupDraftImage? {
            guard let jpeg = jpeg(size: size), let variants = ImageVariants.make(original: jpeg) else { return nil }
            let file = "ui-\(rawValue).jpg", thumbFile = "ui-\(rawValue).thumb.jpg"
            try FileManager.default.createDirectory(at: AppServices.groupDrafts, withIntermediateDirectories: true)
            try jpeg.write(to: AppServices.groupDrafts.appending(path: file))
            try variants.thumbnail.write(to: AppServices.groupDrafts.appending(path: thumbFile))
            return GroupDraftImage(sha256: "ui-\(rawValue)", thumb: "ui-\(rawValue)-thumb", thumbhash: variants.thumbhash, width: variants.width,
                                   height: variants.height, file: file, thumbFile: thumbFile)
        }
    }
}
