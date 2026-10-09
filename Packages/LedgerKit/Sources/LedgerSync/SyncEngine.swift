import Foundation
import LedgerDomain
import LedgerPersistence

public actor SyncEngine {
    public enum Status: Equatable, Sendable {
        case idle, syncing, offline, identityLost
    }

    enum Connection: Equatable {
        case disconnected, connecting, handshaking, online, identityLost
    }

    struct Feed {
        var position: Int64
        var held: [Int64: SyncInboundAction] = [:]
        var fetching: Int64?
    }

    static let batchBytes = 7 * 1024 * 1024

    public let store: LedgerStore
    public let client: RelayClient
    let chat: ChatSync?
    let pageSize: Int
    let makeTransport: @Sendable () -> any SyncTransport
    let timing: SyncTiming
    public internal(set) var status: Status = .idle
    var stopped = false
    private var authenticatingBackup = false
    var connection: Connection = .disconnected
    var transport: (any SyncTransport)?
    var feeds: [EntityID: Feed] = [:]
    var registering: Set<EntityID> = []
    var readyAt: ContinuousClock.Instant?
    var retryDelay: Duration = .seconds(1)
    var cooldownUntil: ContinuousClock.Instant?
    var backoff: Task<Void, Error>?
    var resending = false
    var epoch = 0
    var rehelloEpoch: Int?

    var companionHandler: (@Sendable (CompanionUpdate) -> Void)?

    public func onCompanionLocation(_ handler: @escaping @Sendable (CompanionUpdate) -> Void) {
        companionHandler = handler
    }

    var companionResetHandler: (@Sendable (EntityID?) -> Void)?

    // A new connection replays every position that is still shared, so positions kept from before the reconnect are dropped first.
    public func onCompanionReset(_ handler: @escaping @Sendable (EntityID?) -> Void) {
        companionResetHandler = handler
    }

    public init(store: LedgerStore, client: RelayClient, chat: ChatSync? = nil, pageSize: Int = 500) {
        self.init(store: store, client: client, chat: chat, pageSize: pageSize, transport: { SyncSocket(client: client) }, timing: SyncTiming())
    }

    init(store: LedgerStore, client: RelayClient, chat: ChatSync? = nil, pageSize: Int = 500,
         transport: @escaping @Sendable () -> any SyncTransport, timing: SyncTiming) {
        self.store = store
        self.client = client
        self.chat = chat
        self.pageSize = pageSize
        self.makeTransport = transport
        self.timing = timing
    }

    public func shutdown() async {
        stopped = true
        backoff?.cancel()
        transport?.close()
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
                try? await sync(ledgerId: ledgerId)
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

    func sync(ledgerId: EntityID) async throws {
        try requireRunning()
        guard let ledger = try store.syncLedgers().first(where: { $0.ledgerId == ledgerId }), ledger.state == .active else { return }
        do {
            let registered = try await client.ensureLedger(ledgerId, shared: ledger.shared)
            try requireRunning()
            try store.prepareSync(ledgerId: ledgerId, generation: registered.generation, shared: registered.shared)
            try await push(ledgerId)
            try await pull(ledgerId)
        } catch RelayError.membershipRemoved {
            try store.setSyncState(ledgerId: ledgerId, .removed)
        } catch RelayError.cloudSyncOff {
            try store.detachAccount(soloLedgerIds: [ledgerId])
        } catch RelayError.identityLost {
            status = .identityLost
            throw RelayError.identityLost
        }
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
        while true {
            try requireRunning()
            let page = try await client.pull(ledgerId: ledgerId, after: after, limit: pageSize)
            try requireRunning()
            guard let last = page.actions.last?.serverSeq else { return }
            try store.receive(ledgerId: ledgerId, actions: page.actions)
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
