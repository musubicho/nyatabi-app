import Foundation
import LedgerDomain
import LedgerPersistence

extension SyncEngine {
    func signal() {
        let ready = waiters
        waiters = []
        ready.forEach { $0.resume() }
    }

    func waitFor<T>(_ check: () throws -> T?) async throws -> T {
        let since = timing.now()
        let timer = Task { [weak self, timing] in
            while (try? await timing.sleep(Self.replyTimeout)) != nil { await self?.signal() }
        }
        defer { timer.cancel() }
        while true {
            try Task.checkCancellation()
            if stopped { throw CancellationError() }
            if let value = try check() { return value }
            if timing.now() - max(since, lastInbound ?? since) >= Self.replyTimeout { throw RelayError.offline }
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiters.append($0) }
            } onCancel: {
                Task { await self.signal() }
            }
        }
    }

    func waitOnline() async throws {
        if connection == .identityLost { throw RelayError.identityLost }
        if connection == .online { return }
        guard running else { throw RelayError.offline }
        let attempt = connection == .disconnected ? epoch + 1 : epoch
        if connection == .disconnected { wake() }
        _ = try await waitFor { () throws -> Bool? in
            switch connection {
            case .online: return true
            case .identityLost: throw RelayError.identityLost
            case .disconnected where epoch >= attempt: throw RelayError.offline
            default: return nil
            }
        }
    }

    // A ledger the server creates on `register` is answered through its join announcement, so any `ledger` frame for it counts as the reply.
    func register(_ ledgerId: EntityID, shared: Bool) async throws -> SyncLedgerState {
        try await waitOnline()
        let mine = epoch
        let seen = replies[ledgerId]?.count ?? 0
        if awaitingRegister.insert(ledgerId).inserted || shared { try await send(.register(ledgerId: ledgerId, shared: shared)) }
        return try await waitFor { () throws -> SyncLedgerState? in
            guard epoch == mine else { throw RelayError.offline }
            if let reply = replies[ledgerId], reply.count > seen { return reply.state }
            return confirmed(ledgerId) ? .registered : nil
        }
    }

    func ensureRegistered(_ ledgerId: EntityID) async throws -> Bool {
        guard try activeLedger(ledgerId) != nil else { return false }
        try await waitOnline()
        if confirmed(ledgerId) { return true }
        guard let local = try activeLedger(ledgerId) else { return false }
        switch try await register(ledgerId, shared: local.shared) {
        case .registered, .reset: return confirmed(ledgerId)
        case .removed, .cloudSyncOff: return false
        case .unknown: throw RelayError.rejected(403, "NOT_MEMBER")
        }
    }

    private func activeLedger(_ ledgerId: EntityID) throws -> SyncLedger? {
        try store.syncLedgers().first { $0.ledgerId == ledgerId && $0.state == .active }
    }
}
