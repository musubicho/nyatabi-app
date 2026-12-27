import Foundation
import LedgerDomain
import LedgerPersistence
import Synchronization

public enum GroupSyncError: Error, Equatable, Sendable {
    case rejected(String)
    case timeout
    case tooLong
}

extension GroupSyncError: LocalizedError, CustomNSError, ServerCodedError {
    public static var errorDomain: String { "LedgerSync.GroupSyncError" }

    // Codes reach exported diagnostics; never renumber.
    public var errorCode: Int {
        switch self {
        case .rejected: 1
        case .timeout: 2
        case .tooLong: 3
        }
    }

    public var serverCode: String? {
        if case .rejected(let code) = self, !code.isEmpty { return code }
        return nil
    }

    public var errorUserInfo: [String: Any] { serverCode.map { [ServerErrorCode.userInfoKey: $0] } ?? [:] }

    public var errorDescription: String? {
        switch self {
        case .rejected(let code): ServerErrorCode.message(for: code)
        case .timeout: NetworkFailure(code: URLError.timedOut.rawValue).errorDescription
        case .tooLong: String(localized: "This message is too long.", bundle: .module)
        }
    }
}

public struct GroupTiming: Sendable {
    var readDelay: Duration = .milliseconds(500)
    var reactDelay: Duration = .milliseconds(200)
    var ackTimeout: Duration = .seconds(10)
    var presenceInterval: Duration = .seconds(30)
    var retryDelay: Duration = .seconds(5)
}

public typealias GroupUploader = @Sendable (_ ledgerId: EntityID, _ images: [GroupDraftImage], _ directory: URL) async throws -> Void

public actor GroupSync {
    public nonisolated let store: GroupStore
    public nonisolated let draftDirectory: URL
    let deviceId: EntityID
    let timing: GroupTiming
    let uploader: GroupUploader
    nonisolated let link = Mutex<(@Sendable (SyncOutbound) async throws -> Void)?>(nil)
    public private(set) var isOnline = false {
        didSet {
            connectedFlag.withLock { $0 = isOnline }
            guard isOnline != oldValue else { return }
            let online = isOnline
            connectionWatchers.withLock { watchers in watchers.values.forEach { $0.yield(online) } }
        }
    }
    private nonisolated let connectedFlag = Mutex(false)
    private nonisolated let connectionWatchers = Mutex<[UUID: AsyncStream<Bool>.Continuation]>([:])
    public nonisolated var isConnected: Bool { connectedFlag.withLock { $0 } }

    public nonisolated func connectionChanges() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self)
        let id = UUID()
        connectionWatchers.withLock { $0[id] = continuation }
        continuation.onTermination = { [weak self] _ in self?.connectionWatchers.withLock { $0[id] = nil } }
        return stream
    }
    var catchingUp = true
    var fetching: [EntityID: Int64] = [:]
    var sent: Set<EntityID> = []
    var draining = false
    var drainAgain = false
    var pending: [String: CheckedContinuation<Void, Error>] = [:]
    private var changes: [String: Bool] = [:]
    var reactions: [String: Bool] = [:]
    var reads: [EntityID: Task<Void, Never>] = [:]
    var unconfirmedReads: Set<EntityID> = []
    var foreground: Bool?
    var heartbeat: Task<Void, Never>?
    var retry: Task<Void, Never>?
    var retryBackoff: Duration?
    var userId: String?
    var liveHandler: (@Sendable (GroupMessage) -> Void)?
    var deliveries: [EntityID: [CheckedContinuation<Bool, Never>]] = [:]
    var pages: [EntityID: [CheckedContinuation<Void, Never>]] = [:]
    nonisolated let typingFeed = GroupLedgerFeed<[String]>(empty: [])
    nonisolated let errorFeed = GroupLedgerEvents<GroupAgentError>()
    let photoStore: LedgerStore?
    let photoClient: RelayClient?
    var photoDownloads: Task<Void, Never>?
    var photoDownloadAgain = false
    var photoGeneration = UUID()

    public init(store: GroupStore, client: RelayClient, draftDirectory: URL, userId: String? = nil, photoStore: LedgerStore? = nil) {
        self.init(store: store, deviceId: client.actorId, draftDirectory: draftDirectory, timing: GroupTiming(), userId: userId,
                  photoStore: photoStore, photoClient: client) { ledgerId, images, directory in
            try await client.uploadGroupImages(ledgerId: ledgerId, images: images, directory: directory)
        }
    }

    init(store: GroupStore, deviceId: EntityID, draftDirectory: URL, timing: GroupTiming, userId: String? = nil,
         photoStore: LedgerStore? = nil, photoClient: RelayClient? = nil, uploader: @escaping GroupUploader) {
        self.store = store
        self.userId = userId
        self.deviceId = deviceId
        self.draftDirectory = draftDirectory
        self.timing = timing
        self.uploader = uploader
        self.photoStore = photoStore
        self.photoClient = photoClient
    }

    public var me: GroupIdentity { GroupIdentity(deviceId: deviceId, userId: userId) }

    public static func sendMsgId(_ id: EntityID) -> String { "group-send-\(id.description)" }

    // The server counts JavaScript string length, which is UTF-16 code units.
    public static let bodyLimit = 4000

    static func checkLength(_ body: String) throws {
        guard body.utf16.count <= bodyLimit else { throw GroupSyncError.tooLong }
    }

    public func onLiveMessage(_ handler: @escaping @Sendable (GroupMessage) -> Void) {
        liveHandler = handler
    }

    public func setAccount(userId: String?) {
        guard self.userId != userId else { return }
        photoDownloads?.cancel()
        photoDownloads = nil
        photoGeneration = UUID()
        self.userId = userId
    }

    public nonisolated func cursor(for ledgerId: EntityID) -> GroupCursor {
        let state = try? store.state(ledgerId: ledgerId)
        return GroupCursor(cursor: state?.cursor ?? 0, read: state?.readOrdinal ?? 0, mutedUntil: state?.mutedUntil)
    }

    public func wipe() throws {
        try store.wipe()
        typingFeed.clear()
        settleDeliveries(nil, delivered: false)
        fetching = [:]
        sent = []
        unconfirmedReads = []
    }

    func handshaking() {
        typingFeed.clear()
        catchingUp = true
        fetching = [:]
    }

    func connected() {
        isOnline = true
        catchingUp = false
        sent = []
        reportPresence()
        unconfirmedReads.forEach(scheduleRead)
        Task { await drain() }
        queuePhotos([])
    }

    func disconnected() {
        photoDownloads?.cancel()
        photoDownloads = nil
        photoGeneration = UUID()
        isOnline = false
        heartbeat?.cancel()
        heartbeat = nil
        retry?.cancel()
        retry = nil
        catchingUp = true
        fetching = [:]
        sent = []
        typingFeed.clear()
        settlePages(nil)
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: RelayError.offline) }
    }

    func removed(ledgerId: EntityID) {
        try? store.dropDrafts(ledgerId: ledgerId)
        typingFeed.clear(ledgerId)
        fetching[ledgerId] = nil
    }

    public func setForeground(_ foreground: Bool) {
        self.foreground = foreground
        if isOnline { reportPresence() }
    }

    private func reportPresence() {
        heartbeat?.cancel()
        heartbeat = nil
        guard let foreground else { return }
        post(.presence(foreground: foreground))
        guard foreground else { return }
        let interval = timing.presenceInterval
        heartbeat = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                try? await self.transmit(.presence(foreground: true))
            }
        }
    }

    func receive(_ message: SyncInbound) async throws {
        switch message {
        case let .group(_, _, messages, _): queuePhotos(messages, live: true)
        case let .groupReset(_, _, messages, _), let .groupPage(_, messages, _): queuePhotos(messages)
        default: break
        }
        let retiring = retiringDrafts(message)
        defer { retire(retiring) }
        switch message {
        case let .group(ledgerId, prevSeq, messages, hasMore):
            let replying = fetching[ledgerId] == prevSeq
            switch try store.apply(ledgerId: ledgerId, prevSeq: prevSeq, messages: messages) {
            case .gap:
                try await requestFetch(ledgerId)
            case let .applied(inserted):
                if replying {
                    fetching[ledgerId] = nil
                    if hasMore { try await requestFetch(ledgerId) }
                } else if !catchingUp {
                    announce(inserted)
                }
            }
        case let .groupReset(ledgerId, lastSeq, messages, more):
            try store.reset(ledgerId: ledgerId, lastSeq: lastSeq, messages: messages, more: more)
        case let .groupPage(ledgerId, messages, more):
            try store.page(ledgerId: ledgerId, messages: messages, more: more)
            settlePages(ledgerId)
        case let .groupAck(msgId, _, _, _, changed):
            if pending[msgId] != nil { changes[msgId] = changed }
            acknowledged(msgId)
        case let .groupMember(update):
            try member(update)
        case .groupAgentTyping, .groupAgentError:
            receiveAgent(message)
        default:
            break
        }
    }

    func failed(msgId: String, code: String) {
        if let waiting = pending.removeValue(forKey: msgId) { return waiting.resume(throwing: GroupSyncError.rejected(code)) }
        guard let id = draftId(msgId) else { return }
        sent.remove(id)
        try? store.setDraft(id, state: .failed, error: code)
        settleDeliveries(id, delivered: false)
    }

    public func markRead(ledgerId: EntityID, ordinal: Int64) {
        guard (try? store.markRead(ledgerId: ledgerId, ordinal: ordinal)) == true else { return }
        unconfirmedReads.insert(ledgerId)
        scheduleRead(ledgerId)
    }

    public func mute(ledgerId: EntityID, until: Date?) async throws {
        guard isOnline else { throw RelayError.offline }
        try store.setMuted(ledgerId: ledgerId, until: until)
        try await transmit(.groupMute(ledgerId: ledgerId, until: until))
    }

    public func loadEarlier(ledgerId: EntityID) async throws {
        guard isOnline else { throw RelayError.offline }
        let before = try store.oldestOrdinal(ledgerId: ledgerId) ?? 9_007_199_254_740_991
        try await transmit(.groupHistory(ledgerId: ledgerId, before: before))
    }

    public func edit(ledgerId: EntityID, id: EntityID, body: String, mentions: [String]) async throws {
        try Self.checkLength(body)
        try await request { .groupEdit(msgId: $0, ledgerId: ledgerId, id: id, body: body, mentions: mentions) }
    }

    public func recall(ledgerId: EntityID, id: EntityID) async throws {
        try await request { .groupRecall(msgId: $0, ledgerId: ledgerId, id: id) }
    }

    public func liveStop(ledgerId: EntityID, id: EntityID) async throws {
        try await request { .groupLiveStop(msgId: $0, ledgerId: ledgerId, id: id) }
    }

    public func react(ledgerId: EntityID, id: EntityID, emoji: String, on: Bool, participantId: String) async throws {
        let key = "\(id.description)|\(emoji)"
        if reactions[key] != nil {
            reactions[key] = on
            return
        }
        reactions[key] = on
        try await Task.sleep(for: timing.reactDelay)
        guard let wanted = reactions.removeValue(forKey: key) else { return }
        let current = try store.message(id: id)?.reactions[emoji]?.contains(participantId) ?? false
        guard wanted != current else { return }
        try await request { .groupReact(msgId: $0, ledgerId: ledgerId, id: id, emoji: emoji, on: wanted, participantId: participantId) }
    }

    func transmit(_ message: SyncOutbound) async throws {
        guard let send = link.withLock({ $0 }) else { throw RelayError.offline }
        try await send(message)
    }

    func post(_ message: SyncOutbound) {
        Task { try? await transmit(message) }
    }

    @discardableResult
    func request(_ make: (String) -> SyncOutbound) async throws -> Bool {
        guard isOnline else { throw RelayError.offline }
        let msgId = "group-op-\(EntityID().description)"
        let message = make(msgId)
        let timeout = timing.ackTimeout
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pending[msgId] = continuation
            Task {
                do { try await self.transmit(message) } catch { return await self.finish(msgId, error) }
                try? await Task.sleep(for: timeout)
                await self.finish(msgId, GroupSyncError.timeout)
            }
        }
        return changes.removeValue(forKey: msgId) ?? true
    }

    func finish(_ msgId: String, _ error: Error?) {
        guard let waiting = pending.removeValue(forKey: msgId) else { return }
        if let error { waiting.resume(throwing: error) } else { waiting.resume() }
    }

    private func acknowledged(_ msgId: String) {
        if pending[msgId] != nil { return finish(msgId, nil) }
        guard let id = draftId(msgId) else { return }
        sent.remove(id)
        settleDeliveries(id, delivered: true)
        if let draft = try? store.drafts().first(where: { $0.id == id }) {
            for image in draft.images {
                for file in [image.file, image.thumbFile] { try? FileManager.default.removeItem(at: draftDirectory.appending(path: file)) }
            }
        }
        try? store.removeDraft(id)
    }

    private func retiringDrafts(_ message: SyncInbound) -> [GroupDraft] {
        let rows: [GroupMessage] = switch message {
        case let .group(_, _, messages, _), let .groupReset(_, _, messages, _), let .groupPage(_, messages, _): messages
        default: []
        }
        guard !rows.isEmpty, let drafts = try? store.drafts(), !drafts.isEmpty else { return [] }
        let ids = Set(rows.map(\.id))
        return drafts.filter { ids.contains($0.id) }
    }

    private func retire(_ drafts: [GroupDraft]) {
        for draft in drafts {
            sent.remove(draft.id)
            settleDeliveries(draft.id, delivered: true)
            for image in draft.images {
                for file in [image.file, image.thumbFile] { try? FileManager.default.removeItem(at: draftDirectory.appending(path: file)) }
            }
        }
    }

    private func draftId(_ msgId: String) -> EntityID? {
        msgId.hasPrefix("group-send-") ? EntityID(String(msgId.dropFirst("group-send-".count))) : nil
    }

    private func requestFetch(_ ledgerId: EntityID) async throws {
        guard fetching[ledgerId] == nil else { return }
        let cursor = try store.state(ledgerId: ledgerId)?.cursor ?? 0
        fetching[ledgerId] = cursor
        try await transmit(.groupFetch(ledgerId: ledgerId, after: cursor))
    }

    private func announce(_ inserted: [GroupMessage]) {
        guard let liveHandler else { return }
        for message in inserted where !message.isMine(me) && !message.isRecalled { liveHandler(message) }
    }

    // A read the server has not seen yet is kept and sent again, so a handshake can never move it backwards.
    private func member(_ update: GroupMemberUpdate) throws {
        guard let local = try store.state(ledgerId: update.ledgerId), local.readOrdinal > update.readOrdinal else { return try store.member(update) }
        try store.member(GroupMemberUpdate(ledgerId: update.ledgerId, readOrdinal: local.readOrdinal, mutedUntil: update.mutedUntil, unread: 0,
                                           asOfOrdinal: max(local.readOrdinal, update.asOfOrdinal)))
        unconfirmedReads.insert(update.ledgerId)
        if isOnline { scheduleRead(update.ledgerId) }
    }

    private func scheduleRead(_ ledgerId: EntityID) {
        guard reads[ledgerId] == nil else { return }
        let delay = timing.readDelay
        reads[ledgerId] = Task {
            try? await Task.sleep(for: delay)
            await self.flushRead(ledgerId)
        }
    }

    private func flushRead(_ ledgerId: EntityID) async {
        reads[ledgerId] = nil
        guard isOnline, let state = try? store.state(ledgerId: ledgerId) else { return }
        do {
            try await transmit(.groupRead(ledgerId: ledgerId, ordinal: state.readOrdinal))
            unconfirmedReads.remove(ledgerId)
        } catch {}
    }
}
