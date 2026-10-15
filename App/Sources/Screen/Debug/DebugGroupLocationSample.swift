import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

@MainActor
enum DebugGroupLocationSample {
    static func make(ledgerId: EntityID, me: GroupIdentity, people: GroupPeople, ids: [String: String]) -> (rows: [GroupRow], fixes: [CompanionUpdate]) {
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
        return (rows, fixes)
    }
}
