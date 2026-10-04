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
    let pageSize: Int
    public private(set) var status: Status = .idle
    private var running: Set<EntityID> = []
    private var rerun: Set<EntityID> = []
    private var retryScheduled: Set<EntityID> = []
    private var retryDelay: Duration = .seconds(1)

    public init(store: LedgerStore, client: RelayClient, pageSize: Int = 500) {
        self.store = store
        self.client = client
        self.pageSize = pageSize
    }

    public func leave(ledgerId: EntityID) async throws {
        try await push(ledgerId)
        try await client.removeMember(ledgerId: ledgerId, deviceId: client.actorId)
        try store.setSyncState(ledgerId: ledgerId, .removed)
    }

    public func share(ledgerId: EntityID) async throws {
        try await client.ensureLedger(ledgerId)
        try store.markShared(ledgerId: ledgerId)
        try await sync(ledgerId: ledgerId)
    }

    public func registerForCloud(ledgerId: EntityID) async throws {
        if let existing = try store.syncLedgers().first(where: { $0.ledgerId == ledgerId }) {
            guard existing.state == .active else { throw RelayError.forbidden }
            return
        }
        try await client.ensureLedger(ledgerId)
        try store.markShared(ledgerId: ledgerId)
        schedule(ledgerId)
    }

    @discardableResult
    public func join(token: String) async throws -> EntityID {
        let ledgerId = try await client.redeem(token: token)
        try store.markShared(ledgerId: ledgerId)
        try await sync(ledgerId: ledgerId)
        if let account = try? await client.account() {
            try store.autoClaim(ledgerId: ledgerId, deviceIds: account.deviceIds)
        }
        return ledgerId
    }

    public func shareLocalLedgers() async throws {
        for ledgerId in try store.unsharedLedgerIds() { try await share(ledgerId: ledgerId) }
    }

    public func restore(ledgerIds: [EntityID], claimingFrom deviceIds: [EntityID]) async throws {
        for ledgerId in ledgerIds {
            try store.markShared(ledgerId: ledgerId)
            try await sync(ledgerId: ledgerId)
            guard try store.syncLedgers().first(where: { $0.ledgerId == ledgerId })?.state == .active else { continue }
            try store.autoClaim(ledgerId: ledgerId, deviceIds: deviceIds)
        }
    }

    public func sync(ledgerId: EntityID) async throws {
        guard try store.syncLedgers().first(where: { $0.ledgerId == ledgerId })?.state == .active else { return }
        do {
            try await push(ledgerId)
            try await pull(ledgerId)
            status = .idle
        } catch RelayError.forbidden {
            try store.setSyncState(ledgerId: ledgerId, .removed)
        } catch RelayError.offline {
            status = .offline
            throw RelayError.offline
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

    /// Unlike syncAll, this returns only after the required actions were accepted.
    public func synchronize(_ requirements: [LedgerRequirement]) async throws {
        for requirement in requirements {
            guard let id = EntityID(requirement.ledgerId) else { throw RelayError.forbidden }
            if let existing = try store.syncLedgers().first(where: { $0.ledgerId == id }) {
                guard existing.state == .active else { throw RelayError.forbidden }
                try await sync(ledgerId: id)
            } else {
                try await share(ledgerId: id)
            }
            // sync() records revoked membership without throwing; uploaded actions alone do not grant access.
            guard try store.syncLedgers().first(where: { $0.ledgerId == id })?.state == .active else { throw RelayError.forbidden }
        }
        guard try store.checkUploaded(requirements) else { throw SyncError.invalidAction("Required changes have not been accepted") }
    }

    public func schedule(_ ledgerId: EntityID) {
        guard !retryScheduled.contains(ledgerId) else { return }
        guard !running.contains(ledgerId) else {
            rerun.insert(ledgerId)
            return
        }
        running.insert(ledgerId)
        status = .syncing
        Task { await self.drain(ledgerId) }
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
                for try await event in client.events() {
                    retryDelay = .seconds(1)
                    switch event {
                    case let .seq(ledgerId, seq):
                        if let ledger = try? store.syncLedgers().first(where: { $0.ledgerId == ledgerId }), ledger.state == .active, seq > ledger.cursor {
                            schedule(ledgerId)
                        }
                    case let .removed(ledgerId):
                        try? store.setSyncState(ledgerId: ledgerId, .removed)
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
        repeat {
            rerun.remove(ledgerId)
            do {
                try await sync(ledgerId: ledgerId)
                retryDelay = .seconds(1)
            } catch {
                guard status == .offline || error is RelayError else { break }
                if status == .identityLost { break }
                let delay = nextDelay()
                running.remove(ledgerId)
                retryScheduled.insert(ledgerId)
                Task {
                    try? await Task.sleep(for: delay)
                    await self.retry(ledgerId)
                }
                return
            }
        } while rerun.contains(ledgerId)
        running.remove(ledgerId)
        if running.isEmpty, status == .syncing { status = .idle }
    }

    private func retry(_ ledgerId: EntityID) {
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
            try store.markUploaded(try await client.push(ledgerId: ledgerId, actions: batch))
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
            let page = try await client.pull(ledgerId: ledgerId, after: after, limit: pageSize)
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
