import Foundation
import LedgerDomain
import LedgerPersistence
import Network

public actor SyncEngine {
    public enum Status: Equatable, Sendable {
        case idle, syncing, offline, identityLost
    }

    static let batchBytes = 7 * 1024 * 1024

    public let store: LedgerStore
    public let client: RelayClient
    let chat: ChatSync?
    let pageSize: Int
    public private(set) var status: Status = .idle
    private var running: Set<EntityID> = []
    private var rerun: Set<EntityID> = []
    private var retryScheduled: Set<EntityID> = []
    private var retryDelay: Duration = .seconds(1)
    private var stopped = false
    private var authenticatingBackup = false
    private var jobs: [EntityID: Task<Void, Never>] = [:]
    private var retries: [EntityID: Task<Void, Never>] = [:]

    private var companionHandler: (@Sendable (CompanionUpdate) -> Void)?

    public func onCompanionLocation(_ handler: @escaping @Sendable (CompanionUpdate) -> Void) {
        companionHandler = handler
    }

    private var companionResetHandler: (@Sendable (EntityID?) -> Void)?

    // A new stream replays every position that is still shared, so positions kept from before the reconnect are dropped first.
    public func onCompanionReset(_ handler: @escaping @Sendable (EntityID?) -> Void) {
        companionResetHandler = handler
    }

    public init(store: LedgerStore, client: RelayClient, chat: ChatSync? = nil, pageSize: Int = 500) {
        self.store = store
        self.client = client
        self.chat = chat
        self.pageSize = pageSize
    }

    public func shutdown() async {
        stopped = true
        let tasks = Array(jobs.values) + Array(retries.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
        jobs.removeAll()
        retries.removeAll()
    }

    private func requireRunning() throws {
        try Task.checkCancellation()
        if stopped { throw CancellationError() }
        if try !authenticatingBackup && store.backupRecoveryPending() { throw RelayError.unauthorized }
    }

    public func leave(ledgerId: EntityID) async throws {
        try requireRunning()
        try await push(ledgerId)
        try await client.removeMember(ledgerId: ledgerId, deviceId: client.actorId)
        try requireRunning()
        try store.setSyncState(ledgerId: ledgerId, .removed)
    }

    public func share(ledgerId: EntityID, shared: Bool = true) async throws {
        try requireRunning()
        try await client.ensureLedger(ledgerId, shared: shared)
        try requireRunning()
        try store.markShared(ledgerId: ledgerId)
        try await sync(ledgerId: ledgerId)
    }

    @discardableResult
    public func join(token: String) async throws -> EntityID {
        try requireRunning()
        let ledgerId = try await client.redeem(token: token)
        try requireRunning()
        try store.markShared(ledgerId: ledgerId)
        try await sync(ledgerId: ledgerId)
        if let account = try? await client.account() {
            try store.autoClaim(ledgerId: ledgerId, deviceIds: account.deviceIds)
        }
        return ledgerId
    }

    public func shareLocalLedgers() async throws {
        for ledgerId in try store.unsharedLedgerIds() { try await share(ledgerId: ledgerId, shared: false) }
    }

    public func setCloudSync(_ enabled: Bool) async throws {
        try requireRunning()
        if !enabled {
            if let account = try await client.account() { try await restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds) }
            for ledger in try store.syncLedgers() where ledger.state == .active && !ledger.shared { try await sync(ledgerId: ledger.ledgerId) }
        }
        let deleted = try await client.setCloudSync(enabled)
        try requireRunning()
        if enabled {
            for ledgerId in try store.unsharedLedgerIds() {
                try store.markShared(ledgerId: ledgerId)
                schedule(ledgerId)
            }
        } else {
            try store.detachAccount(soloLedgerIds: deleted)
        }
    }

    /// Called after the current account has authenticated this installation with the relay.
    public func recoverBackup(accountId: String, ledgerIds: [EntityID], deviceIds: [EntityID], cloudSync: Bool) async throws {
        let authors = try store.backupAuthors(accountId: accountId)
        guard !stopped else { throw CancellationError() }
        authenticatingBackup = true
        defer { authenticatingBackup = false }
        try store.setBillingActors(deviceIds + authors)
        if cloudSync { try await shareLocalLedgers() }
        let active = try store.syncLedgers().filter { $0.state == .active }.map(\.ledgerId)
        try await restore(ledgerIds: Array(Set(ledgerIds + active)).sorted(), claimingFrom: deviceIds + authors)
        try requireRunning()
        try store.finishBackupRecovery(accountId: accountId)
    }

    public func restore(ledgerIds: [EntityID], claimingFrom deviceIds: [EntityID]) async throws {
        try requireRunning()
        for ledgerId in ledgerIds {
            if let existing = try store.syncLedgers().first(where: { $0.ledgerId == ledgerId }), existing.state != .active { continue }
            try store.markShared(ledgerId: ledgerId)
            try await sync(ledgerId: ledgerId)
            guard try store.syncLedgers().first(where: { $0.ledgerId == ledgerId })?.state == .active else { continue }
            try store.autoClaim(ledgerId: ledgerId, deviceIds: deviceIds)
        }
    }

    public func sync(ledgerId: EntityID) async throws {
        try requireRunning()
        guard let ledger = try store.syncLedgers().first(where: { $0.ledgerId == ledgerId }), ledger.state == .active else { return }
        do {
            let registered = try await client.ensureLedger(ledgerId, shared: ledger.shared)
            try requireRunning()
            try store.prepareSync(ledgerId: ledgerId, generation: registered.generation, shared: registered.shared)
            try await push(ledgerId)
            try await pull(ledgerId)
            status = .idle
        } catch RelayError.membershipRemoved {
            try store.setSyncState(ledgerId: ledgerId, .removed)
        } catch RelayError.cloudSyncOff {
            try store.detachAccount(soloLedgerIds: [ledgerId])
        } catch RelayError.offline {
            status = .offline
            throw RelayError.offline
        } catch RelayError.network(let code) {
            status = .offline
            throw RelayError.network(code)
        } catch RelayError.identityLost {
            status = .identityLost
            throw RelayError.identityLost
        }
    }

    public func syncAll() async {
        for ledger in (try? store.syncLedgers()) ?? [] where ledger.state == .active {
            schedule(ledger.ledgerId)
        }
    }

    public func schedule(_ ledgerId: EntityID) {
        guard !stopped else { return }
        guard !retryScheduled.contains(ledgerId) else { return }
        guard !running.contains(ledgerId) else {
            rerun.insert(ledgerId)
            return
        }
        running.insert(ledgerId)
        status = .syncing
        jobs[ledgerId] = Task { await self.drain(ledgerId) }
    }

    public func run() async {
        let monitor = NWPathMonitor()
        let online = AsyncStream<Void> { continuation in
            monitor.pathUpdateHandler = { path in if path.status == .satisfied { continuation.yield() } }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "SyncEngine.path"))
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in online { await self.syncAll() } }
            group.addTask { await self.listen() }
            if let chat { group.addTask { await chat.run() } }
            group.addTask {
                do {
                    for try await _ in self.store.observePendingCount().values(in: self.store.writer) { await self.syncAll() }
                } catch {}
            }
        }
    }

    private func listen() async {
        while !Task.isCancelled {
            do {
                var fresh = true
                for try await event in client.events() {
                    retryDelay = .seconds(1)
                    if fresh {
                        fresh = false
                        companionResetHandler?(nil)
                    }
                    switch event {
                    case let .seq(ledgerId, seq):
                        if let ledger = try? store.syncLedgers().first(where: { $0.ledgerId == ledgerId }), ledger.state == .active, seq > ledger.cursor {
                            schedule(ledgerId)
                        }
                    case let .removed(ledgerId):
                        // A notification may also mean sign-out or lost server state; verify actual revocation.
                        companionResetHandler?(ledgerId)
                        schedule(ledgerId)
                    case .chat:
                        await chat?.schedule()
                    case let .transfer(transfer):
                        if let chat { Task { await chat.transferRequested(transfer) } }
                    case let .location(update):
                        companionHandler?(update)
                    }
                }
            } catch RelayError.identityLost {
                status = .identityLost
                return
            } catch {}
            try? await Task.sleep(for: nextDelay())
        }
    }

    private func drain(_ ledgerId: EntityID) async {
        defer { jobs[ledgerId] = nil }
        repeat {
            rerun.remove(ledgerId)
            do {
                try await sync(ledgerId: ledgerId)
                retryDelay = .seconds(1)
            } catch {
                guard !stopped, !Task.isCancelled else { break }
                guard status == .offline || error is RelayError else { break }
                if status == .identityLost { break }
                let delay = nextDelay()
                running.remove(ledgerId)
                retryScheduled.insert(ledgerId)
                retries[ledgerId] = Task {
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled else { return }
                    await self.retry(ledgerId)
                }
                return
            }
        } while rerun.contains(ledgerId)
        running.remove(ledgerId)
        if running.isEmpty, status == .syncing { status = .idle }
    }

    private func retry(_ ledgerId: EntityID) {
        retries[ledgerId] = nil
        retryScheduled.remove(ledgerId)
        schedule(ledgerId)
    }

    private func nextDelay() -> Duration {
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, .seconds(60))
        return delay + .milliseconds(Int.random(in: 0...500))
    }

    private func push(_ ledgerId: EntityID) async throws {
        while true {
            try requireRunning()
            let pending = try store.pendingActions(ledgerId: ledgerId, limit: pageSize)
            guard !pending.isEmpty else { return }
            var batch: [SyncAction] = []
            var bytes = 0
            for action in pending {
                bytes += action.payload.utf8.count
                if !batch.isEmpty, bytes > Self.batchBytes { break }
                batch.append(action)
            }
            try await upload(ledgerId, batch)
        }
    }

    private func upload(_ ledgerId: EntityID, _ batch: [SyncAction]) async throws {
        do {
            try requireRunning()
            let accepted = try await client.push(ledgerId: ledgerId, actions: batch)
            try requireRunning()
            try store.markUploaded(accepted)
        } catch let error as RelayError where error.rejectsBatch {
            guard batch.count > 1 else {
                try store.markRejected(batch[0].id)
                return
            }
            try await upload(ledgerId, Array(batch.prefix(batch.count / 2)))
            try await upload(ledgerId, Array(batch.dropFirst(batch.count / 2)))
        }
    }

    private func pull(_ ledgerId: EntityID) async throws {
        guard var after = try store.syncLedgers().first(where: { $0.ledgerId == ledgerId })?.cursor else { return }
        var blocked = false
        while true {
            try requireRunning()
            let page = try await client.pull(ledgerId: ledgerId, after: after, limit: pageSize)
            try requireRunning()
            guard let last = page.actions.last?.serverSeq else { return }
            let deferred = try store.applyRemote(page.actions)
            if !blocked, let first = deferred.compactMap(\.serverSeq).min() {
                blocked = true
                try store.advanceCursor(ledgerId: ledgerId, to: first - 1)
            }
            if !blocked { try store.advanceCursor(ledgerId: ledgerId, to: last) }
            after = last
            if !page.hasMore { return }
        }
    }
}

extension RelayError {
    var rejectsBatch: Bool {
        switch self {
        case .tooLarge, .rejected(422, _): true
        default: false
        }
    }
}
