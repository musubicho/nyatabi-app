import Foundation
import LedgerDomain
import LedgerPersistence
import Observation

@MainActor @Observable
final class CompanionLive {
    struct Share: Equatable {
        var until: Date
        var messageId: EntityID
    }

    enum StopError: LocalizedError, Equatable {
        case notSharing

        var errorDescription: String? {
            String(localized: "This live location hasn't started on this device yet. Try again in a moment.")
        }
    }

    private(set) var watching: Set<EntityID> = []
    private(set) var shares: [EntityID: Share] = [:]
    @ObservationIgnored private var expiries: [EntityID: Task<Void, Never>] = [:]
    @ObservationIgnored private var followed = false
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let wait: @MainActor (Date) async -> Void
    @ObservationIgnored private let isSharing: @MainActor (EntityID) -> Bool
    @ObservationIgnored private let stopReporting: @MainActor (EntityID) -> Void
    @ObservationIgnored private let liveStop: @MainActor (_ ledgerId: EntityID, _ messageId: EntityID) async throws -> Void
    @ObservationIgnored private let changed: @MainActor () -> Void

    init(now: @escaping () -> Date = Date.init,
         wait: @escaping @MainActor (Date) async -> Void = { try? await Task.sleep(for: .seconds(max(0, $0.timeIntervalSinceNow))) },
         isSharing: @escaping @MainActor (EntityID) -> Bool,
         stopReporting: @escaping @MainActor (EntityID) -> Void,
         liveStop: @escaping @MainActor (_ ledgerId: EntityID, _ messageId: EntityID) async throws -> Void,
         changed: @escaping @MainActor () -> Void) {
        self.now = now
        self.wait = wait
        self.isSharing = isSharing
        self.stopReporting = stopReporting
        self.liveStop = liveStop
        self.changed = changed
    }

    var ledgers: Set<EntityID> { watching.union(shares.keys) }

    func isSharingLive(_ ledgerId: EntityID) -> Bool { shares[ledgerId] != nil }

    func watch(_ on: Bool, ledgerId: EntityID) {
        if on { watching.insert(ledgerId) } else { watching.remove(ledgerId) }
    }

    func stop(ledgerId: EntityID) async throws {
        guard let share = shares[ledgerId] else { throw StopError.notSharing }
        try await liveStop(ledgerId, share.messageId)
    }

    func follow(_ rows: [GroupMessage]) {
        let at = now()
        var active: [EntityID: (id: EntityID, live: GroupLive)] = [:]
        for row in rows where row.isActiveLive(at: at) {
            guard case let .live(live)? = row.location else { continue }
            if let current = active[row.ledgerId], current.live.startedAt >= live.startedAt { continue }
            active[row.ledgerId] = (row.id, live)
        }
        if !followed {
            followed = true
            clearEnded(rows, active: Set(active.keys), at: at)
        }
        var touched = false
        for ledgerId in shares.keys where active[ledgerId] == nil {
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

    private func clearEnded(_ rows: [GroupMessage], active: Set<EntityID>, at: Date) {
        let recent = at.addingTimeInterval(-Self.relayRetention)
        let ended = Set(rows.compactMap { row -> EntityID? in
            guard case let .live(live)? = row.location, !row.isActiveLive(at: at) else { return nil }
            let endedAt = [live.stoppedAt, row.deletedAt].compactMap { $0 }.reduce(live.expiresAt, min)
            return endedAt > recent ? row.ledgerId : nil
        })
        for ledgerId in ended.subtracting(active).sorted() where !isSharing(ledgerId) {
            stopReporting(ledgerId)
        }
    }

    private static let relayRetention: TimeInterval = 24 * 60 * 60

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
