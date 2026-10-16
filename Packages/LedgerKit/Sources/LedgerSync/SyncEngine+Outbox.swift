import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence

extension SyncEngine {
    static let outboxWindow: Duration = .milliseconds(200)
    static let drainLimit = 2000
    static let pushBytes = 1024 * 1024
    static let actionBytes = 256 * 1024
    static let settlingCodes: Set<String> = ["VALIDATION_FAILED", "ACTION_ID_CONFLICT", "NOT_MEMBER", "MEMBERSHIP_REMOVED", "NOT_OWNER", "LEDGER_COMPLETED"]
    static let pushActions = 500
    private static let pushOverhead = 128

    func watchOutbox() async {
        do {
            for try await count in store.observePendingUploads().values(in: store.writer) { pendingChanged(count) }
        } catch is CancellationError {
        } catch {
            await NetworkDiagnostics.shared.record(.init("sync.observe"), phase: "failed", error: error)
        }
    }

    private func pendingChanged(_ count: Int) {
        pendingCount = count
        updateStatus()
        scheduleOutbox()
    }

    func scheduleOutbox() {
        guard !stopped, pendingCount > 0, window == nil else { return }
        let delay = outboxRetry ?? Self.outboxWindow
        window = Task { [weak self, timing] in
            guard (try? await timing.sleep(delay)) != nil else { return }
            await self?.closeWindow()
        }
    }

    private func closeWindow() async {
        window = nil
        await drainOutbox()
    }

    func updateStatus() {
        guard connection == .online else { return }
        status = inFlight.isEmpty && pendingCount == 0 ? .idle : .syncing
    }

    func confirmed(_ ledgerId: EntityID) -> Bool {
        connection == .online && feeds[ledgerId] != nil && !awaitingRegister.contains(ledgerId)
    }

    // Only the handshake vouches that a ledger is caught up; a later `ledger` frame may still be followed by catch-up pages.
    private func caughtUp(_ ledgerId: EntityID) -> Bool {
        guard settled.contains(ledgerId), confirmed(ledgerId), let feed = feeds[ledgerId] else { return false }
        return feed.held.isEmpty && feed.fetching == nil
    }

    func drainOutbox() async {
        guard !stopped, connection == .online, inFlight.isEmpty, let pending = try? store.pendingUploads(limit: Self.drainLimit) else { return }
        await upload(pending.filter { confirmed($0.ledgerId) })
    }

    func uploading(_ id: String) -> Bool { inFlight.values.contains { $0[id] != nil } }

    // The server restores original authors only for a whole `restore` push, so any ledger holding another device's action goes up that way.
    func upload(_ actions: [SyncAction]) async {
        var fitting: [SyncAction] = []
        var unsendable: Set<SyncRejection.LocalReason> = []
        for action in actions {
            if let reason = Self.unsendable(action) {
                unsendable.insert(reason)
                try? store.markRejected(action.id)
            } else {
                fitting.append(action)
            }
        }
        for reason in unsendable { SyncRejection(local: reason).record() }
        let restoring = Set(fitting.filter { $0.actorId != client.actorId }.map(\.ledgerId))
        for restore in [false, true] {
            for batch in Self.batches(fitting.filter { restoring.contains($0.ledgerId) == restore }) {
                let msgId = UUID().uuidString
                inFlight[msgId] = Dictionary(batch.map { ($0.id, $0.ledgerId) }) { first, _ in first }
                updateStatus()
                do {
                    try await send(.push(msgId: msgId, restore: restore, actions: batch))
                } catch {
                    inFlight[msgId] = nil
                    return
                }
            }
        }
    }

    static func batches(_ actions: [SyncAction]) -> [[SyncAction]] {
        var batches: [[SyncAction]] = []
        var bytes = 0
        for action in actions {
            let size = size(action)
            if let last = batches.last, last.count < pushActions, bytes + size <= pushBytes {
                batches[batches.count - 1].append(action)
                bytes += size
            } else {
                batches.append([action])
                bytes = pushOverhead + size
            }
        }
        return batches
    }

    private static func size(_ action: SyncAction) -> Int { action.payload.utf8.count + 256 }

    private static func unsendable(_ action: SyncAction) -> SyncRejection.LocalReason? {
        if action.payload.utf8.count > actionBytes { return .tooLarge }
        return (try? JSONSerialization.jsonObject(with: Data(action.payload.utf8))) is [String: Any] ? nil : .notObject
    }

    func acknowledged(_ msgId: String, _ accepted: [SyncAccepted], _ rejected: [SyncRejected], _ ranges: [SyncAckRange]) async throws {
        let batch = inFlight.removeValue(forKey: msgId) ?? [:]
        if barriers.contains(msgId) { acked.insert(msgId) }
        if !accepted.isEmpty { try store.markUploaded(accepted.map { ($0.id, $0.seq) }) }
        var lost: [EntityID: SyncLedgerState] = [:]
        var refusedIds: [SyncRefusal: [String]] = [:]
        for code in Set(rejected.map(\.code)) { SyncRejection(.ack, server: code).record() }
        for item in rejected {
            switch item.code {
            case "VALIDATION_FAILED", "ACTION_ID_CONFLICT": try store.markRejected(item.id)
            case "NOT_MEMBER": if let ledgerId = batch[item.id] { lost[ledgerId] = .unknown }
            case "MEMBERSHIP_REMOVED": if let ledgerId = batch[item.id] { lost[ledgerId] = .removed }
            case "NOT_OWNER", "LEDGER_COMPLETED":
                guard let ledgerId = batch[item.id] else { break }
                refusedIds[SyncRefusal(ledgerId: ledgerId, reason: item.code == "NOT_OWNER" ? .notOwner : .ledgerCompleted, count: 0), default: []].append(item.id)
            default: break
            }
        }
        for (refusal, ids) in refusedIds.sorted(by: { $0.key.ledgerId.description < $1.key.ledgerId.description }) {
            let count = try store.rollBackRefused(ids)
            if count > 0 { refusedHandler?(SyncRefusal(ledgerId: refusal.ledgerId, reason: refusal.reason, count: count)) }
        }
        for range in ranges { try await covered(range) }
        for (ledgerId, state) in lost { try await ledger(ledgerId, state, generation: nil, shared: nil) }
        if !batch.isEmpty {
            let settled = !accepted.isEmpty || rejected.contains { Self.settlingCodes.contains($0.code) }
            if settled { outboxRetry = nil } else { backOffOutbox() }
        }
        roundEnded()
    }

    func pushFailed(_ msgId: String, _ code: String) {
        if barriers.contains(msgId) { refused[msgId] = code }
        guard inFlight.removeValue(forKey: msgId) != nil else { return }
        if code != "RATE_LIMITED" { backOffOutbox() }
        roundEnded()
    }

    // The server names no message when it cannot parse one, so the whole round is given up and retried later.
    func dropRound(_ code: String) {
        for msgId in barriers { refused[msgId] = code }
        guard !inFlight.isEmpty else { return }
        inFlight = [:]
        backOffOutbox()
        roundEnded()
    }

    private func backOffOutbox() {
        outboxRetry = min((outboxRetry ?? .milliseconds(500)) * 2, .seconds(60))
        window?.cancel()
        window = nil
    }

    private func roundEnded() {
        updateStatus()
        if inFlight.isEmpty { scheduleOutbox() }
    }

    // An empty push is answered in order after everything sent before it, so its ack means earlier pushes and catch-ups have arrived.
    func barrier() async throws {
        var retry: Duration = .seconds(1)
        while true {
            let msgId = UUID().uuidString
            let mine = epoch
            let sent = hellos
            barriers.insert(msgId)
            defer {
                barriers.remove(msgId)
                acked.remove(msgId)
                refused[msgId] = nil
            }
            try await send(.push(msgId: msgId, restore: false, actions: []))
            var unparsed = false
            let done = try await waitFor(progress: { syncFrames }) { () throws -> Bool? in
                guard epoch == mine, connection == .handshaking || connection == .online else { throw RelayError.offline }
                if acked.contains(msgId) { return true }
                if let code = refused[msgId] {
                    guard code == "RATE_LIMITED" || code == "BAD_MESSAGE" else { throw RelayError.barrierRefused }
                    unparsed = code == "BAD_MESSAGE"
                    return false
                }
                return hellos == sent ? nil : false
            }
            if done { return }
            if unparsed {
                try await timing.sleep(retry)
                retry = min(retry * 2, .seconds(60))
            }
            try await waitOnline()
        }
    }

    func sync(ledgerId: EntityID) async throws {
        try requireRunning()
        var stalls = 0
        while try await ensureRegistered(ledgerId) {
            let pending = try store.pendingActions(ledgerId: ledgerId, limit: Self.drainLimit)
            if pending.isEmpty, caughtUp(ledgerId) { return }
            await upload(pending.filter { !uploading($0.id) })
            try await barrier()
            guard !pending.isEmpty else { return }
            let left = Set(try store.pendingActions(ledgerId: ledgerId, limit: Self.drainLimit).map(\.id))
            if left.isEmpty { return }
            stalls = pending.allSatisfy { left.contains($0.id) } ? stalls + 1 : 0
            if stalls == 3 { throw RelayError.stalled }
        }
    }
}
