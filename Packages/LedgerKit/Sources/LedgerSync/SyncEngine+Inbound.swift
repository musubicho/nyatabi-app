import Foundation
import LedgerDomain
import LedgerPersistence

extension SyncEngine {
    func handle(_ message: SyncInbound) async throws {
        if connection == .handshaking, !message.isPing { handshakeFrames += 1 }
        switch message {
        case .ready:
            connection = .online
            settled = Set(feeds.keys)
            updateStatus()
            if readyAt == nil { readyAt = timing.now() }
            for ledgerId in Array(feeds.keys) { try await fetchIfNeeded(ledgerId, more: false) }
            await drainOutbox()
            await group?.connected()
        case .ping:
            break
        case let .ack(msgId, accepted, rejected):
            syncFrames += 1
            try await acknowledged(msgId, accepted, rejected)
        case let .actions(ledgerId, actions, hasMore):
            progress[ledgerId, default: 0] += 1
            syncFrames += 1
            try await receive(ledgerId, actions, hasMore: hasMore)
        case let .ledger(ledgerId, state, generation, shared):
            awaitingRegister.remove(ledgerId)
            progress[ledgerId, default: 0] += 1
            syncFrames += 1
            replies[ledgerId] = ((replies[ledgerId]?.count ?? 0) + 1, state)
            try await ledger(ledgerId, state, generation: generation, shared: shared)
        case let .chat(events, _):
            guard let chat else { break }
            try await chat.receive(events)
            if let last = events.last?.seq { try await send(.chatAck(seq: last)) }
            chatFrames += 1
        case let .transfer(transfer):
            if let chat { Task { await chat.transferRequested(transfer) } }
        case let .location(update):
            companionHandler?(update)
        case .agentEvent, .agentError:
            routeAgent(message)
        case .group, .groupReset, .groupPage, .groupAck, .groupMember:
            if let ledgerId = message.groupLedgerId { try store.markGroupShared(ledgerId: ledgerId) }
            try await group?.receive(message)
        case let .error(code, retryAfter, msgId):
            if let msgId, msgId.hasPrefix("group-") { await group?.failed(msgId: msgId, code: code) }
            else if let msgId { pushFailed(msgId, code) } else if code == "BAD_MESSAGE" { dropRound(code) }
            guard code == "RATE_LIMITED" else { break }
            coolDown(for: .seconds(retryAfter ?? 10))
            if msgId == nil { rehandshake() }
        }
    }

    // Only a reply to our own fetch continues on `hasMore`; handshake, register and join catch-ups are paged to the end by the server.
    private func receive(_ ledgerId: EntityID, _ actions: [SyncInboundAction], hasMore: Bool) async throws {
        guard var feed = feeds[ledgerId] else { return }
        let reply = feed.fetching.map { after in actions.first.map { $0.seq == after + 1 } ?? true } ?? false
        if reply { feed.fetching = nil }
        for action in actions where action.seq > feed.position { feed.held[action.seq] = action }
        try applyHeld(ledgerId, &feed)
        feeds[ledgerId] = feed
        if connection == .online { try await fetchIfNeeded(ledgerId, more: reply && hasMore) }
    }

    // Fan-out skips the writer, so seqs taken by our own pushes are only known from their acks.
    func advance(_ ledgerId: EntityID, over own: Set<Int64>) async throws {
        guard var feed = feeds[ledgerId] else { return }
        var moved = true
        while moved {
            let start = feed.position
            while own.contains(feed.position + 1) { feed.position += 1 }
            try applyHeld(ledgerId, &feed)
            moved = feed.position != start
        }
        feeds[ledgerId] = feed
        if connection == .online { try await fetchIfNeeded(ledgerId, more: false) }
    }

    private func applyHeld(_ ledgerId: EntityID, _ feed: inout Feed) throws {
        var run: [SyncInboundAction] = []
        while let next = feed.held.removeValue(forKey: feed.position + Int64(run.count) + 1) { run.append(next) }
        guard let last = run.last else { return }
        try store.receive(ledgerId: ledgerId, actions: run.map { $0.action(in: ledgerId) })
        feed.position = last.seq
    }

    private func fetchIfNeeded(_ ledgerId: EntityID, more: Bool) async throws {
        guard var feed = feeds[ledgerId], feed.fetching == nil, more || !feed.held.isEmpty else { return }
        feed.fetching = feed.position
        feeds[ledgerId] = feed
        try await send(.fetch(ledgerId: ledgerId, after: feed.position, limit: nil))
    }

    func ledger(_ ledgerId: EntityID, _ state: SyncLedgerState, generation: String?, shared: Bool?) async throws {
        let local = try store.syncLedgers().first { $0.ledgerId == ledgerId }
        settled.remove(ledgerId)
        switch state {
        case .registered, .reset:
            guard let generation, let shared, local.map({ $0.state == .active }) ?? true else {
                feeds[ledgerId] = nil
                return
            }
            if local == nil { try store.markShared(ledgerId: ledgerId) }
            try store.prepareSync(ledgerId: ledgerId, generation: generation, shared: shared)
            let kept = local.flatMap { $0.generation == generation ? $0.cursor : nil }
            if kept == nil || feeds[ledgerId] == nil { feeds[ledgerId] = Feed(position: kept ?? 0) }
            scheduleOutbox()
        case .removed:
            feeds[ledgerId] = nil
            if local?.state == .active { try store.setSyncState(ledgerId: ledgerId, .removed) }
            await group?.removed(ledgerId: ledgerId)
            companionResetHandler?(ledgerId)
        case .unknown:
            feeds[ledgerId] = nil
            guard let local, local.state == .active, registering.insert(ledgerId).inserted else { return }
            awaitingRegister.insert(ledgerId)
            try await send(.register(ledgerId: ledgerId, shared: local.shared))
        case .cloudSyncOff:
            feeds[ledgerId] = nil
            try store.detachAccount(soloLedgerIds: [ledgerId])
        }
    }
}

private extension SyncInbound {
    var isPing: Bool {
        if case .ping = self { true } else { false }
    }
}
