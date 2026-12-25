import Foundation
import LedgerDomain
import LedgerPersistence
import Synchronization

struct PendingAsk {
    var ledgerId: EntityID
    var triggerId: EntityID?

    func matches(_ error: GroupAgentError) -> Bool {
        guard ledgerId == error.ledgerId else { return false }
        switch (triggerId, error.triggerId) {
        case let (mine?, theirs?): return mine == theirs
        case (_, nil): return error.code == .suggestionExpired
        case (nil, _?): return false
        }
    }
}

extension GroupSync {
    public nonisolated func suggestions(ledgerId: EntityID) -> AsyncStream<[GroupSuggestion]> {
        suggestionFeed.stream(ledgerId)
    }

    public nonisolated func agentTyping(ledgerId: EntityID) -> AsyncStream<[String]> {
        typingFeed.stream(ledgerId)
    }

    public nonisolated func agentErrors(ledgerId: EntityID) -> AsyncStream<GroupAgentError> {
        errorFeed.stream(ledgerId)
    }

    public func ask(ledgerId: EntityID, suggestionId: EntityID) async throws {
        let triggerId = suggestionFeed.value(ledgerId).first { $0.id == suggestionId }?.triggerId
        var msgId: String?
        defer { if let msgId { asks[msgId] = nil } }
        do {
            try await request { id in
                msgId = id
                asks[id] = PendingAsk(ledgerId: ledgerId, triggerId: triggerId)
                return .groupAgentAsk(msgId: id, ledgerId: ledgerId, suggestionId: suggestionId, context: .current)
            }
        } catch RelayError.offline {
            throw RelayError.offline
        } catch {
            dropSuggestion(ledgerId, suggestionId)
            throw error
        }
        dropSuggestion(ledgerId, suggestionId)
    }

    // Runs a mention of Musubi again after its turn failed. A refusal (an old server, or not the mention's author) throws; a turn that fails
    // again arrives on agentErrors like the first one.
    public func retryAgent(ledgerId: EntityID, triggerId: EntityID) async throws {
        var msgId: String?
        defer { if let msgId { asks[msgId] = nil } }
        try await request { id in
            msgId = id
            asks[id] = PendingAsk(ledgerId: ledgerId, triggerId: triggerId)
            return .groupAgentRetry(msgId: id, ledgerId: ledgerId, triggerId: triggerId, context: .current)
        }
    }

    public func dismiss(ledgerId: EntityID, suggestionId: EntityID) {
        dropSuggestion(ledgerId, suggestionId)
        guard isOnline else { return }
        post(.groupAgentDismiss(ledgerId: ledgerId, suggestionId: suggestionId))
    }

    public func resolve(ledgerId: EntityID, id: EntityID, state: GroupCardResolution) async throws {
        try await request { .groupAgentResolve(msgId: $0, ledgerId: ledgerId, id: id, state: state) }
    }

    public func resolveWeather(ledgerId: EntityID, id: EntityID, participantId: String, state: GroupCardResolution) async throws -> Bool {
        try await request { .groupWeatherResolve(msgId: $0, ledgerId: ledgerId, id: id, participantId: participantId, state: state) }
    }

    func receiveAgent(_ message: SyncInbound) {
        switch message {
        case let .groupAgentSuggest(suggestion):
            let remaining = suggestion.expiresAt.timeIntervalSinceNow
            guard remaining > 0 else { return }
            suggestionFeed.update(suggestion.ledgerId) { list in
                list.removeAll { $0.id == suggestion.id }
                list.append(suggestion)
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(remaining))
                await self?.dropSuggestion(suggestion.ledgerId, suggestion.id)
            }
        case let .groupAgentTyping(ledgerId, invokedBy, on):
            typingFeed.update(ledgerId) { list in
                list.removeAll { $0 == invokedBy }
                if on { list.append(invokedBy) }
            }
        case let .groupAgentError(error):
            for (msgId, ask) in asks where ask.matches(error) {
                asks[msgId] = nil
                finish(msgId, error)
            }
            if error.code == .suggestionExpired, let triggerId = error.triggerId {
                suggestionFeed.update(error.ledgerId) { list in list.removeAll { $0.triggerId == triggerId } }
            }
            errorFeed.emit(error.ledgerId, error)
        default:
            break
        }
    }

    func dropSuggestion(_ ledgerId: EntityID, _ id: EntityID) {
        suggestionFeed.update(ledgerId) { list in list.removeAll { $0.id == id } }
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
