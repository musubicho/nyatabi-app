import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence
import Network

struct SyncTiming: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
}

extension SyncEngine {
    public func run() async {
        let monitor = NWPathMonitor()
        let paths = AsyncStream<Bool> { continuation in
            monitor.pathUpdateHandler = { path in continuation.yield(path.status == .satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "SyncEngine.path"))
        }
        client.onRateLimited { [weak self] delay in Task { await self?.coolDown(for: delay) } }
        running = true
        started = true
        defer {
            running = false
            signal()
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                var satisfied = true
                for await now in paths {
                    if now, !satisfied { await self.wake() }
                    satisfied = now
                }
            }
            group.addTask { await self.maintain() }
            group.addTask { await self.watchOutbox() }
            if let chat { group.addTask { await chat.run() } }
        }
        await settleSpawned()
    }

    // The store may be closed or replaced as soon as the engine stops, so nothing the engine started may still hold or use it.
    func settleSpawned() async {
        let spawned = [window, rehelloTask].compactMap { $0 }
        window = nil
        rehelloTask = nil
        spawned.forEach { $0.cancel() }
        for task in spawned { await task.value }
    }

    public func refresh() async {
        if connection == .identityLost || connection == .upgradeRequired {
            connection = .disconnected
            wake()
            return
        }
        guard connection == .online else {
            if connection == .disconnected { wake() }
            return
        }
        guard !resending, rehelloEpoch != epoch else { return }
        resending = true
        defer { resending = false }
        try? await hello()
    }

    // At launch the scene's first foreground lands right after connect()'s own handshake, so a fresh connection has nothing to catch up.
    public func refreshOnForeground() async {
        if connection == .online, let readyAt, timing.now() - readyAt < .seconds(5) { return }
        await refresh()
    }

    public func dropConnection() {
        transport?.close()
    }

    func wake() {
        backoff?.cancel()
    }

    func coolDown(for delay: Duration) {
        let until = timing.now() + delay
        if cooldownUntil.map({ $0 < until }) ?? true { cooldownUntil = until }
    }

    // The server drops any message over its rate limit without saying which, so the handshake is redone once the cooldown ends.
    func rehandshake() {
        guard !stopped, rehelloEpoch != epoch else { return }
        let mine = epoch
        rehelloEpoch = mine
        rehelloTask = Task {
            await self.coolingOff()
            await self.rehello(mine)
        }
    }

    private func rehello(_ mine: Int) async {
        if rehelloEpoch == mine { rehelloEpoch = nil }
        guard !stopped, epoch == mine, !resending, connection == .handshaking || connection == .online else { return }
        try? await hello()
    }

    func send(_ message: SyncOutbound) async throws {
        if client.compatibility.requiresUpgrade { throw RelayError.upgradeRequired }
        guard let transport else { throw RelayError.offline }
        await coolingOff()
        try await transport.send(message)
    }

    func hello() async throws {
        let ledgers = try store.syncLedgers().filter { $0.state == .active }
        feeds = Dictionary(uniqueKeysWithValues: ledgers.map { ($0.ledgerId, Feed(position: $0.cursor)) })
        settled = []
        registering = []
        awaitingRegister = []
        inFlight = [:]
        hellos += 1
        connection = .handshaking
        status = .syncing
        let cursors = ledgers.map { SyncLedgerCursor(id: $0.ledgerId, cursor: $0.cursor, generation: $0.generation, group: $0.shared ? group?.cursor(for: $0.ledgerId) : nil) }
        await group?.handshaking()
        try await send(.hello(ledgers: cursors, chatCursor: try store.chatCursor()))
    }

    private func maintain() async {
        while !stopped, !Task.isCancelled {
            await coolingOff()
            guard !stopped, !Task.isCancelled else { return }
            if !authenticatingBackup, (try? store.backupRecoveryPending()) != false {
                await pause(.seconds(60))
                continue
            }
            do {
                try await connect()
            } catch let error as RelayError where error == .identityLost || error == .upgradeRequired {
                disconnect()
                await group?.disconnected()
                connection = error == .upgradeRequired ? .upgradeRequired : .identityLost
                status = error == .upgradeRequired ? .upgradeRequired : .identityLost
                signal()
                while (connection == .identityLost || connection == .upgradeRequired), !stopped, !Task.isCancelled { await pause(.seconds(3600)) }
                continue
            } catch {
                // The socket already records transport failures; local store and frame errors would otherwise loop silently.
                if !(error is URLError || error is RelayError || error is CancellationError) {
                    await NetworkDiagnostics.shared.record(.init("sync.session"), phase: "failed", error: error)
                }
                status = .offline
            }
            disconnect()
            await group?.disconnected()
            guard !stopped, !Task.isCancelled else { return }
            await pause(nextDelay())
        }
    }

    private func connect() async throws {
        try await client.requireServerAccess()
        let transport = makeTransport()
        self.transport = transport
        epoch += 1
        connection = .connecting
        status = .syncing
        try await transport.connect()
        companionResetHandler?(nil)
        try await hello()
        for try await message in transport.messages {
            try await handle(message)
            signal()
        }
        status = .offline
    }

    private func disconnect() {
        transport?.close()
        transport = nil
        if let readyAt, timing.now() - readyAt >= .seconds(30) { retryDelay = .seconds(1) }
        readyAt = nil
        connection = .disconnected
        feeds = [:]
        settled = []
        registering = []
        awaitingRegister = []
        inFlight = [:]
        dropAgentStreams()
        signal()
    }

    private func pause(_ delay: Duration) async {
        let sleep = Task { [timing] in try await timing.sleep(delay) }
        backoff = sleep
        _ = await withTaskCancellationHandler { await sleep.result } onCancel: { sleep.cancel() }
        backoff = nil
    }

    private func nextDelay() -> Duration {
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, .seconds(60))
        return delay + .milliseconds(Int.random(in: 0...500))
    }

    private func coolingOff() async {
        while let until = cooldownUntil {
            let left = until - timing.now()
            guard left > .zero else {
                cooldownUntil = nil
                return
            }
            do { try await timing.sleep(left) } catch { return }
        }
    }
}
