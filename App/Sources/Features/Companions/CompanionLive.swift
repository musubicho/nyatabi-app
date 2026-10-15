import Foundation
import LedgerDomain
import LedgerPersistence
import Observation

@MainActor @Observable
final class CompanionLive {
    struct Share: Equatable {
        var until: Date
        var messageId: EntityID?
    }

    private(set) var watching: Set<EntityID> = []
    private(set) var shares: [EntityID: Share] = [:]
    @ObservationIgnored private var expiries: [EntityID: Task<Void, Never>] = [:]
    @ObservationIgnored private var rows: [GroupMessage] = []
    @ObservationIgnored private var ended: Set<EntityID> = []
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let wait: @MainActor (Date) async -> Void
    @ObservationIgnored private let isSharing: @MainActor (EntityID) -> Bool
    @ObservationIgnored private let stopReporting: @MainActor (EntityID) -> Void
    @ObservationIgnored private let changed: @MainActor () -> Void

    init(now: @escaping () -> Date = Date.init,
         wait: @escaping @MainActor (Date) async -> Void = { try? await Task.sleep(for: .seconds(max(0, $0.timeIntervalSinceNow))) },
         isSharing: @escaping @MainActor (EntityID) -> Bool,
         stopReporting: @escaping @MainActor (EntityID) -> Void,
         changed: @escaping @MainActor () -> Void) {
        self.now = now
        self.wait = wait
        self.isSharing = isSharing
        self.stopReporting = stopReporting
        self.changed = changed
    }

    var ledgers: Set<EntityID> { watching.union(shares.keys) }

    func isSharingLive(_ ledgerId: EntityID) -> Bool { shares[ledgerId] != nil }

    func watch(_ on: Bool, ledgerId: EntityID) {
        if on { watching.insert(ledgerId) } else { watching.remove(ledgerId) }
    }

    func start(ledgerId: EntityID, until: Date) {
        guard until > now() else { return }
        begin(ledgerId, Share(until: until, messageId: nil))
        changed()
    }

    func stop(ledgerId: EntityID) {
        ended.formUnion(rows.filter { $0.ledgerId == ledgerId }.map(\.id))
        if let id = shares[ledgerId]?.messageId { ended.insert(id) }
        end(ledgerId)
    }

    func follow(_ rows: [GroupMessage]) {
        self.rows = rows
        let at = now()
        var active: [EntityID: (id: EntityID, live: GroupLive)] = [:]
        for row in rows where row.isActiveLive(at: at) && !ended.contains(row.id) {
            guard case let .live(live)? = row.location else { continue }
            if let current = active[row.ledgerId], current.live.startedAt >= live.startedAt { continue }
            active[row.ledgerId] = (row.id, live)
        }
        var touched = false
        for (ledgerId, share) in shares where active[ledgerId] == nil && share.messageId != nil {
            end(ledgerId, notify: false)
            touched = true
        }
        for (ledgerId, row) in active {
            let share = Share(until: row.live.expiresAt, messageId: row.id)
            guard shares[ledgerId] != share else { continue }
            begin(ledgerId, share)
            touched = true
        }
        if touched { changed() }
    }

    private func begin(_ ledgerId: EntityID, _ share: Share) {
        shares[ledgerId] = share
        expiries[ledgerId]?.cancel()
        let wait = self.wait
        expiries[ledgerId] = Task { [weak self] in
            await wait(share.until)
            guard !Task.isCancelled, let self, self.shares[ledgerId] == share else { return }
            self.end(ledgerId)
        }
    }

    private func end(_ ledgerId: EntityID, notify: Bool = true) {
        guard shares.removeValue(forKey: ledgerId) != nil else { return }
        expiries.removeValue(forKey: ledgerId)?.cancel()
        if !isSharing(ledgerId) { stopReporting(ledgerId) }
        if notify { changed() }
    }
}
