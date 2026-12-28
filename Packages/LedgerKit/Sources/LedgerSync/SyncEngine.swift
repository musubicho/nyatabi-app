import AppDiagnostics
import Foundation
import LedgerDomain
import LedgerPersistence

public actor SyncEngine {
    public enum Status: Equatable, Sendable {
        case idle, syncing, offline, identityLost, upgradeRequired
    }

    enum Connection: Equatable {
        case disconnected, connecting, handshaking, online, identityLost, upgradeRequired
    }

    struct Feed {
        var position: Int64
        var held: [SyncFrame] = []
        var fetching: Int64?
    }

    static let replyTimeout: Duration = .seconds(60)
    static let chatFetchRounds = 10

    public let store: LedgerStore
    public let client: RelayClient
    let chat: ChatSync?
    public nonisolated let group: GroupSync?
    let makeTransport: @Sendable () -> any SyncTransport
    let timing: SyncTiming
    public internal(set) var status: Status = .idle
    var stopped = false
    var running = false
    var started = false
    var authenticatingBackup = false
    var connection: Connection = .disconnected {
        didSet { SyncInspector.shared.connection(connection, epoch: epoch) }
    }
    var transport: (any SyncTransport)?
    var feeds: [EntityID: Feed] = [:]
    var settled: Set<EntityID> = []
    var registering: Set<EntityID> = []
    var awaitingRegister: Set<EntityID> = []
    var replies: [EntityID: (count: Int, state: SyncLedgerState)] = [:]
    var readyAt: ContinuousClock.Instant?
    var progress: [EntityID: Int] = [:]
    var syncFrames = 0
    var chatFrames = 0
    var handshakeFrames = 0
    var retryDelay: Duration = .seconds(1)
    var cooldownUntil: ContinuousClock.Instant? {
        didSet { if (oldValue == nil) != (cooldownUntil == nil) { SyncInspector.shared.cooldown(cooldownUntil != nil) } }
    }
    var backoff: Task<Void, Error>?
    var resending = false
    var epoch = 0
    var hellos = 0
    var rehelloEpoch: Int?
    var waiters: [CheckedContinuation<Void, Never>] = []
    var inFlight: [String: [String: EntityID]] = [:]
    var barriers: Set<String> = []
    var acked: Set<String> = []
    var refused: [String: String] = [:]
    var pendingCount = 0
    var outboxRetry: Duration?
    var window: Task<Void, Never>?
    var rehelloTask: Task<Void, Never>?
    var agentStreams: [String: AsyncThrowingStream<SyncInbound, Error>.Continuation] = [:]

    var companionHandler: (@Sendable (CompanionUpdate) -> Void)?

    public func onCompanionLocation(_ handler: @escaping @Sendable (CompanionUpdate) -> Void) {
        companionHandler = handler
    }

    var companionResetHandler: (@Sendable (EntityID?) -> Void)?
    var refusedHandler: (@Sendable (SyncRefusal) -> Void)?

    public func onRefused(_ handler: @escaping @Sendable (SyncRefusal) -> Void) {
        refusedHandler = handler
    }

    // A new connection replays every position that is still shared, so positions kept from before the reconnect are dropped first.
    public func onCompanionReset(_ handler: @escaping @Sendable (EntityID?) -> Void) {
        companionResetHandler = handler
    }

    public init(store: LedgerStore, client: RelayClient, chat: ChatSync? = nil, group: GroupSync? = nil) {
        self.init(store: store, client: client, chat: chat, group: group, transport: { SyncSocket(client: client) }, timing: SyncTiming())
    }

    init(store: LedgerStore, client: RelayClient, chat: ChatSync? = nil, group: GroupSync? = nil, transport: @escaping @Sendable () -> any SyncTransport, timing: SyncTiming) {
        self.store = store
        self.client = client
        self.chat = chat
        self.group = group
        self.makeTransport = transport
        self.timing = timing
        group?.link.withLock { $0 = { [weak self] message in
            guard let self else { throw RelayError.offline }
            try await self.send(message)
        } }
        chat?.catchUp.withLock { $0 = { [weak self] in
            guard let self else { throw RelayError.offline }
            try await self.fetchChat()
        } }
    }

    public func shutdown() async {
        stopped = true
        backoff?.cancel()
        transport?.close()
        signal()
        await settleSpawned()
    }

    func requireRunning() throws {
        try Task.checkCancellation()
        if stopped { throw CancellationError() }
        if try !authenticatingBackup && store.backupRecoveryPending() { throw RelayError.recoveryPending }
    }

    public func leave(ledgerId: EntityID) async throws {
        try requireRunning()
        try await sync(ledgerId: ledgerId)
        try await client.removeMember(ledgerId: ledgerId, deviceId: client.actorId)
        try requireRunning()
        try store.setSyncState(ledgerId: ledgerId, .removed)
    }

    public func share(ledgerId: EntityID, shared: Bool = true) async throws {
        try requireRunning()
        switch try await register(ledgerId, shared: shared) {
        case .registered, .reset: break
        case .cloudSyncOff: throw RelayError.cloudSyncOff
        case .removed: throw RelayError.membershipRemoved
        case .unknown: throw RelayError.rejected(403, "NOT_MEMBER")
        }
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
                do { try await sync(ledgerId: ledgerId) } catch { await NetworkDiagnostics.shared.record(.init("sync.cloudSync"), phase: "failed", error: error) }
            }
        } else {
            try store.detachAccount(soloLedgerIds: deleted)
        }
    }

    // Called after the current account has authenticated this installation with the relay.
    public func recoverBackup(accountId: String, ledgerIds: [EntityID], deviceIds: [EntityID], cloudSync: Bool) async throws {
        let authors = try store.backupAuthors(accountId: accountId)
        guard !stopped else { throw CancellationError() }
        authenticatingBackup = true
        defer {
            authenticatingBackup = false
            if (try? store.backupRecoveryPending()) != false { transport?.close() }
        }
        try store.setBillingActors(deviceIds + authors)
        if cloudSync { try await shareLocalLedgers() }
        let active = try store.syncLedgers().filter { $0.state == .active }.map(\.ledgerId)
        try await restore(ledgerIds: Array(Set(ledgerIds + active)).sorted(), claimingFrom: deviceIds + authors)
        try requireRunning()
        try store.finishBackupRecovery(accountId: accountId)
    }

    // ledgerIds are the account's active memberships on the relay, so a ledger signing out made read-only here comes back.
    // A local copy the user deleted stays deleted.
    public func restore(ledgerIds: [EntityID], claimingFrom deviceIds: [EntityID]) async throws {
        try requireRunning()
        for ledgerId in ledgerIds {
            if let existing = try store.syncLedgers().first(where: { $0.ledgerId == ledgerId }), existing.state == .discarded { continue }
            try store.markShared(ledgerId: ledgerId)
            try await sync(ledgerId: ledgerId)
            guard try store.syncLedgers().first(where: { $0.ledgerId == ledgerId })?.state == .active else { continue }
            try store.autoClaim(ledgerId: ledgerId, deviceIds: deviceIds)
        }
    }
}
