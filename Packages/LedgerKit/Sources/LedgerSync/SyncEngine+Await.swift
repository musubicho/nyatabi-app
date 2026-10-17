import Foundation
import LedgerDomain
import LedgerPersistence

extension SyncEngine {
    func signal() {
        let ready = waiters
        waiters = []
        ready.forEach { $0.resume() }
    }

    // The timeout restarts only when the caller's progress counter moves, so traffic the caller does not count cannot keep a stuck wait alive.
    func waitFor<T>(progress: () -> Int, _ check: () throws -> T?) async throws -> T {
        var mark = progress()
        var since = timing.now()
        let timer = Task { [weak self, timing] in
            while (try? await timing.sleep(Self.replyTimeout)) != nil { await self?.signal() }
        }
        defer { timer.cancel() }
        while true {
            try Task.checkCancellation()
            if stopped { throw CancellationError() }
            guard running || !started else { throw RelayError.offline }
            if let value = try check() { return value }
            if progress() != mark {
                mark = progress()
                since = timing.now()
            } else if timing.now() - since >= Self.replyTimeout {
                throw RelayError.offline
            }
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiters.append($0) }
            } onCancel: {
                Task { [weak self] in await self?.signal() }
            }
        }
    }

    func waitOnline() async throws {
        if client.compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
        if connection == .upgradeRequired { throw RelayError.upgradeRequired }
        if connection == .identityLost { throw RelayError.identityLost }
        if connection == .online { return }
        guard running || !started else { throw RelayError.offline }
        let attempt = connection == .disconnected ? epoch + 1 : epoch
        if connection == .disconnected { wake() }
        _ = try await waitFor(progress: { epoch + handshakeFrames }) { () throws -> Bool? in
            switch connection {
            case .online: return true
            case .identityLost: throw RelayError.identityLost
            case .upgradeRequired: throw RelayError.upgradeRequired
            case .disconnected where epoch >= attempt: throw RelayError.offline
            default: return nil
            }
        }
    }

    // A ledger the server creates on `register` is answered through its join announcement, so any `ledger` frame for it counts as the reply.
    func register(_ ledgerId: EntityID, shared: Bool) async throws -> SyncLedgerState {
        while true {
            try await waitOnline()
            let mine = epoch
            let sent = hellos
            var seen = replies[ledgerId]?.count ?? 0
            if awaitingRegister.insert(ledgerId).inserted || shared { try await send(.register(ledgerId: ledgerId, shared: shared)) }
            let answered = try await waitFor(progress: { progress[ledgerId] ?? 0 }) { () throws -> Bool? in
                guard epoch == mine, connection == .handshaking || connection == .online else { throw RelayError.offline }
                if let reply = replies[ledgerId], reply.count > seen {
                    // A handshake can answer `unknown` while the engine is already registering the ledger again; that answer is not ours.
                    guard reply.state == .unknown, awaitingRegister.contains(ledgerId) else { return true }
                    seen = reply.count
                }
                if confirmed(ledgerId) { return true }
                return hellos == sent ? nil : false
            }
            guard answered else { continue }
            if let reply = replies[ledgerId], reply.count > seen { return reply.state }
            return .registered
        }
    }

    func fetchChat() async throws {
        for _ in 0..<Self.chatFetchRounds {
            try await waitOnline()
            let mine = epoch
            let seen = chatFrames
            let before = try store.chatCursor()
            try await send(.chatFetch(after: before))
            try await waitFor(progress: { chatFrames }) { () throws -> Bool? in
                guard epoch == mine, connection == .online else { throw RelayError.offline }
                return chatFrames > seen ? true : nil
            }
            guard try store.chatCursor() > before else { return }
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
