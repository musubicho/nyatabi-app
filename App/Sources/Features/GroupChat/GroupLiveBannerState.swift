import Foundation
import LedgerDomain
import LedgerPersistence

struct GroupLiveBannerState: Equatable {
    struct Sharer: Equatable {
        var participantId: String
        var name: String
        var avatar: String?
        var mine: Bool
        var expiresAt: Date
    }

    static let maxShown = 3
    private static let tickTolerance: TimeInterval = 1

    let sharers: [Sharer]
    let devices: Set<EntityID>
    let canStop: Bool
    let shown: Sharer
    let now: Date
    let nextUpdate: Date

    init?(messages: [GroupMessage], people: GroupPeople, me: GroupIdentity, now: Date) {
        let active = messages.compactMap { message -> (message: GroupMessage, live: GroupLive)? in
            guard message.isActiveLive(at: now), case let .live(live)? = message.location else { return nil }
            return (message, live)
        }
        .sorted { $0.live.startedAt < $1.live.startedAt }
        guard !active.isEmpty else { return nil }
        var sharers: [Sharer] = []
        for (message, live) in active {
            if let index = sharers.firstIndex(where: { $0.participantId == message.senderParticipantId }) {
                sharers[index].expiresAt = max(sharers[index].expiresAt, live.expiresAt)
                continue
            }
            sharers.append(Sharer(participantId: message.senderParticipantId, name: people.name(of: message),
                                  avatar: people.participants[message.senderParticipantId]?.avatar, mine: message.isMine(me), expiresAt: live.expiresAt))
        }
        sharers = sharers.filter { !$0.mine } + sharers.filter(\.mine)
        guard let shown = sharers.last(where: \.mine) ?? sharers.min(by: { $0.expiresAt < $1.expiresAt }) else { return nil }
        self.sharers = sharers
        self.shown = shown
        self.now = now
        devices = Set(active.map(\.message.senderDeviceId))
        canStop = active.contains { $0.message.senderDeviceId == me.deviceId }
        let minutes = Self.minutesLeft(until: shown.expiresAt, now: now)
        let tick = shown.expiresAt.addingTimeInterval(-Double(minutes - 1) * 60)
        nextUpdate = min(tick, active.map(\.live.expiresAt).min() ?? tick)
    }

    var title: String {
        if sharers.count > Self.maxShown { return String(localized: "\(sharers.count) people are sharing location") }
        if sharers.count == 1 {
            return shown.mine ? String(localized: "You're sharing your location") : String(localized: "\(shown.name) is sharing location")
        }
        let names = sharers.map { $0.mine ? String(localized: "liveBanner.you", defaultValue: "you") : $0.name }
        return String(localized: "\(names.formatted(.list(type: .and, width: .narrow))) are sharing location")
    }

    var detail: String {
        let left = Self.duration(minutes: Self.minutesLeft(until: shown.expiresAt, now: now))
        return shown.mine
            ? String(localized: "Yours: \(left) left · Tap to view the map")
            : String(localized: "\(shown.name): \(left) left · Tap to view the map")
    }

    static func minutesLeft(until end: Date, now: Date) -> Int {
        max(1, Int(((end.timeIntervalSince(now) - tickTolerance) / 60).rounded(.up)))
    }

    static func duration(minutes: Int) -> String {
        Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    }
}
