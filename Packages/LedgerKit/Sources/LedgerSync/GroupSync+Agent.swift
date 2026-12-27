import Foundation
import LedgerDomain
import LedgerPersistence
import Synchronization

extension GroupSync {
    public nonisolated func agentTyping(ledgerId: EntityID) -> AsyncStream<[String]> {
        typingFeed.stream(ledgerId)
    }

    public nonisolated func agentErrors(ledgerId: EntityID) -> AsyncStream<GroupAgentError> {
        errorFeed.stream(ledgerId)
    }

    // A run on this phone failed: shown like a failed server run.
    public nonisolated func reportAgentError(_ error: GroupAgentError) {
        errorFeed.emit(error.ledgerId, error)
    }

    // Posts what a run on this phone wrote; resolves on the server's ack.
    public func postAgentReply(_ post: GroupAgentPost) async throws {
        try await request { .groupAgentPost(msgId: $0, post: post) }
    }

    // "Musubi is typing" for a run on this phone: shown here at once and relayed to the other members.
    public func setAgentTyping(ledgerId: EntityID, participantId: String, on: Bool) {
        typingFeed.update(ledgerId) { list in
            list.removeAll { $0 == participantId }
            if on { list.append(participantId) }
        }
        guard isOnline else { return }
        post(.groupAgentTyping(ledgerId: ledgerId, participantId: participantId, on: on))
    }

    // Waits until a queued message reaches the server: true once it is acked or arrives, false when it fails or the group is wiped.
    public func delivered(_ draftId: EntityID) async -> Bool {
        if (try? store.message(id: draftId)) != nil { return true }
        guard (try? store.drafts())?.contains(where: { $0.id == draftId && $0.state != .failed }) == true else { return false }
        return await withCheckedContinuation { deliveries[draftId, default: []].append($0) }
    }

    // The trigger and the messages before it, paging older history in from the server until `count` earlier ones are here or none are left.
    public func agentHistory(ledgerId: EntityID, through trigger: GroupMessage, count: Int) async throws -> [GroupMessage] {
        var rounds = 0
        while true {
            let earlier = try store.messages(ledgerId: ledgerId, before: trigger.ordinal, limit: count * 2).filter { $0.deletedAt == nil }
            let complete = try store.state(ledgerId: ledgerId)?.historyComplete ?? true
            if earlier.count >= count || complete || !isOnline || rounds >= 3 { return Array(earlier.suffix(count)) + [trigger] }
            rounds += 1
            try await loadEarlier(ledgerId: ledgerId)
            let timeout = Task { [weak self] in
                try await Task.sleep(for: .seconds(10))
                await self?.settlePages(ledgerId)
            }
            await withCheckedContinuation { pages[ledgerId, default: []].append($0) }
            timeout.cancel()
        }
    }

    public func resolve(ledgerId: EntityID, id: EntityID, state: GroupCardResolution) async throws {
        try await request { .groupAgentResolve(msgId: $0, ledgerId: ledgerId, id: id, state: state) }
    }

    public func resolveWeather(ledgerId: EntityID, id: EntityID, participantId: String, state: GroupCardResolution) async throws -> Bool {
        try await request { .groupWeatherResolve(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, state: state) }
    }

    func settleDeliveries(_ draftId: EntityID?, delivered: Bool) {
        let ids = draftId.map { [$0] } ?? Array(deliveries.keys)
        for id in ids { deliveries.removeValue(forKey: id)?.forEach { $0.resume(returning: delivered) } }
    }

    func settlePages(_ ledgerId: EntityID?) {
        let ids = ledgerId.map { [$0] } ?? Array(pages.keys)
        for id in ids { pages.removeValue(forKey: id)?.forEach { $0.resume() } }
    }

    func receiveAgent(_ message: SyncInbound) {
        switch message {
        case let .groupAgentTyping(ledgerId, invokedBy, on):
            typingFeed.update(ledgerId) { list in
                list.removeAll { $0 == invokedBy }
                if on { list.append(invokedBy) }
            }
        case let .groupAgentError(error):
            errorFeed.emit(error.ledgerId, error)
        default:
            break
        }
    }
}

final class GroupLedgerFeed<Value: Sendable & Equatable>: Sendable {
    private struct State {
        var values: [EntityID: Value] = [:]
        var watchers: [UUID: (ledgerId: EntityID, continuation: AsyncStream<Value>.Continuation)] = [:]
    }

    private let empty: Value
    private let state = Mutex(State())

    init(empty: Value) {
        self.empty = empty
    }

    func value(_ ledgerId: EntityID) -> Value {
        state.withLock { $0.values[ledgerId] ?? empty }
    }

    func stream(_ ledgerId: EntityID) -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        state.withLock { state in
            state.watchers[id] = (ledgerId, continuation)
            continuation.yield(state.values[ledgerId] ?? empty)
        }
        continuation.onTermination = { [weak self] _ in self?.state.withLock { _ = $0.watchers.removeValue(forKey: id) } }
        return stream
    }

    func update(_ ledgerId: EntityID, _ change: (inout Value) -> Void) {
        state.withLock { state in
            let before = state.values[ledgerId] ?? empty
            var after = before
            change(&after)
            guard after != before else { return }
            state.values[ledgerId] = after == empty ? nil : after
            for watcher in state.watchers.values where watcher.ledgerId == ledgerId { watcher.continuation.yield(after) }
        }
    }

    func clear(_ ledgerId: EntityID? = nil) {
        let ledgers = state.withLock { state in ledgerId.map { [$0] } ?? Array(state.values.keys) }
        for ledger in ledgers { update(ledger) { $0 = empty } }
    }
}

final class GroupLedgerEvents<Value: Sendable>: Sendable {
    private let watchers = Mutex<[UUID: (ledgerId: EntityID, continuation: AsyncStream<Value>.Continuation)]>([:])

    func stream(_ ledgerId: EntityID) -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        let id = UUID()
        watchers.withLock { $0[id] = (ledgerId, continuation) }
        continuation.onTermination = { [weak self] _ in self?.watchers.withLock { _ = $0.removeValue(forKey: id) } }
        return stream
    }

    func emit(_ ledgerId: EntityID, _ value: Value) {
        watchers.withLock { watchers in
            for watcher in watchers.values where watcher.ledgerId == ledgerId { watcher.continuation.yield(value) }
        }
    }
}
