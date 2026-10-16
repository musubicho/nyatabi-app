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
            try store.retryParked()
            for ledgerId in Array(feeds.keys) { try await fetchIfNeeded(ledgerId, more: false) }
            await drainOutbox()
            await group?.connected()
        case .ping:
            break
        case let .ack(msgId, accepted, rejected, ranges):
            syncFrames += 1
            try await acknowledged(msgId, accepted, rejected, ranges)
        case let .actions(frame):
            progress[frame.ledgerId, default: 0] += 1
            syncFrames += 1
            try await receive(frame)
        case let .ledger(ledgerId, state, generation, shared, role):
            awaitingRegister.remove(ledgerId)
            progress[ledgerId, default: 0] += 1
            syncFrames += 1
            replies[ledgerId] = ((replies[ledgerId]?.count ?? 0) + 1, state)
            try await ledger(ledgerId, state, generation: generation, shared: shared)
            if let role, state == .registered || state == .reset { try store.setRole(ledgerId: ledgerId, role) }
        case let .roles(entries):
            for entry in entries { try store.setRole(ledgerId: entry.ledgerId, entry.role) }
        case let .ledgerRole(ledgerId, role):
            try store.setRole(ledgerId: ledgerId, role)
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
        case .group, .groupReset, .groupPage, .groupAck, .groupMember, .groupAgentSuggest, .groupAgentTyping, .groupAgentError:
            if let ledgerId = message.groupLedgerId { try store.markGroupShared(ledgerId: ledgerId) }
            try await group?.receive(message)
        case let .error(code, retryAfter, msgId):
            SyncRejection(.frame, server: code).record()
            if let msgId, msgId.hasPrefix("group-") { await group?.failed(msgId: msgId, code: code) }
            else if let msgId { pushFailed(msgId, code) } else if code == "BAD_MESSAGE" { dropRound(code) }
            guard code == "RATE_LIMITED" else { break }
            coolDown(for: .seconds(retryAfter ?? 10))
            if msgId == nil { rehandshake() }
        }
    }

    // Only a reply to our own fetch continues on `hasMore`; handshake, register and join catch-ups are paged to the end by the server.
    private func receive(_ frame: SyncFrame) async throws {
        guard var feed = feeds[frame.ledgerId] else { return }
        let reply = feed.fetching == frame.prevSeq
        if reply { feed.fetching = nil }
        feed.held.append(frame)
        try applyHeld(frame.ledgerId, &feed)
        feeds[frame.ledgerId] = feed
        if connection == .online { try await fetchIfNeeded(frame.ledgerId, more: reply && frame.hasMore) }
    }

    // Fan-out skips the writer, so the range our own push covered only arrives in its ack.
    func covered(_ range: SyncAckRange) async throws {
        guard var feed = feeds[range.ledgerId] else { return }
        feed.held.append(SyncFrame(ledgerId: range.ledgerId, prevSeq: range.prevSeq, through: range.through, actions: [], unknown: [], hasMore: false))
        try applyHeld(range.ledgerId, &feed)
        feeds[range.ledgerId] = feed
        if connection == .online { try await fetchIfNeeded(range.ledgerId, more: false) }
    }

    private func applyHeld(_ ledgerId: EntityID, _ feed: inout Feed) throws {
        while let index = feed.held.firstIndex(where: { $0.prevSeq <= feed.position }) {
            let frame = feed.held.remove(at: index)
            guard frame.through > feed.position else { continue }
            try store.receive(ledgerId: ledgerId, actions: frame.actions.map { $0.action(in: ledgerId) }, unknown: frame.unknown, through: frame.through)
            feed.position = frame.through
        }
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
            try store.prepareSync(ledgerId: ledgerId, generation: generation, shared: shared, restart: state == .reset)
            let kept = state == .reset ? nil : local.flatMap { $0.generation == generation ? $0.cursor : nil }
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
