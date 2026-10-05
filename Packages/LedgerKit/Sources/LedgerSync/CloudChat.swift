import Foundation
import LedgerDomain
import LedgerPersistence

public struct CloudTurnContext: Sendable {
    public var locale: String
    public var timeZone: String
    public var actorId: EntityID
    public var displayName: String?

    public init(locale: String, timeZone: String, actorId: EntityID, displayName: String?) {
        self.locale = locale
        self.timeZone = timeZone
        self.actorId = actorId
        self.displayName = displayName
    }

}

public struct CloudQuota: Equatable, Sendable {
    public var isPro: Bool
    public var resetsAt: Date?
}

public struct CloudToolDraft: Equatable, Sendable {
    public var name: String
    public var payload: String?
}

/// The server keeps running a turn after the phone leaves; opening the chat again replays the run from seq 0 over the mirrored history.
@MainActor
public final class CloudChat {
    public private(set) var conversation: Conversation
    public private(set) var toolName: String?
    public private(set) var draft: CloudToolDraft?
    public private(set) var isCompacting = false
    public private(set) var isRunning = false
    public private(set) var isConnected = true
    public private(set) var quota: CloudQuota?
    public private(set) var imageQuota: CloudQuota?
    public var onFinish: (() -> Void)?
    public private(set) var isUnavailable = false
    public var onChange: (() -> Void)?
    public var onConversationChange: (() -> Void)?
    public var defaultTargetId: EntityID?
    public var prepare: (() async throws -> Void)?
    public var prepareLocation: (() async -> UserLocationContext)?
    public var requestLocation: (() async -> UserLocationContext)?
    public var onClientRun: ((Data) throws -> Void)?
    public var prepareResume: ((EntityID) async throws -> Void)?
    public var registerScope: (() async throws -> Void)?
    public private(set) var executionState: CloudExecutionState?
    public private(set) var synchronizationError: String?
    public var synchronizationFailed: Bool { synchronizationError != nil }

    private static let pendingCardsKey = "cloud.pendingCards"
    private let store: LedgerStore
    private let relay: RelayClient
    private let socket: AgentSocket
    private let scope: ConversationScope
    private let defaults: UserDefaults
    private let sessionToken: () -> String?
    private let context: () -> CloudTurnContext
    private var opened = false
    private var cursor: Double?
    private var runId: EntityID?
    private var texts: [String: String] = [:]
    private var finished: Set<String> = []
    private var pendingRequest: String?
    private var refreshing = false
    private var refreshAgain = false
    private var clearDraftAfterRefresh = false
    private var observing: Task<Void, Never>?
    private var watchingChanges: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private var recovery: (runId: EntityID, task: Task<Void, Never>)?
    private var stopping = false
    private var locationTasks: [String: Task<Void, Never>] = [:]
    private var locationResults: [String: UserLocationContext] = [:]
    private var pendingClientConfiguration: Data?
    private var closed = false

    public func shutdown() async {
        closed = true
        stopping = true
        let tasks = [observing, watchingChanges, starting, recovery?.task].compactMap { $0 }
        tasks.forEach { $0.cancel() }
        locationTasks.values.forEach { $0.cancel() }
        for task in tasks { await task.value }
        onChange = nil
        onFinish = nil
        onConversationChange = nil
    }

    public init(store: LedgerStore, relay: RelayClient, socket: AgentSocket, scope: ConversationScope, defaults: UserDefaults = .standard,
                sessionToken: @escaping () -> String?, context: @escaping () -> CloudTurnContext) throws {
        self.store = store
        self.relay = relay
        self.socket = socket
        self.scope = scope
        self.defaults = defaults
        self.sessionToken = sessionToken
        self.context = context
        conversation = try store.openCloudConversation(scope: scope)
        observing = Task { [weak self, socket] in
            for await connected in await socket.connectionStates() {
                guard let self else { return }
                let reconnected = connected && !isConnected
                isConnected = connected
                onChange?()
                if reconnected, executionState?.phase == "waitingForSync", let runId {
                    scheduleRecovery(runId)
                }
            }
        }
        watchingChanges = Task { [weak self, socket] in
            for await changed in await socket.conversationChanges() {
                guard let self else { return }
                if changed == conversation.id { scheduleRefresh() }
            }
        }
    }

    isolated deinit {
        observing?.cancel()
        watchingChanges?.cancel()
        starting?.cancel()
        recovery?.task.cancel()
        locationTasks.values.forEach { $0.cancel() }
    }

    @discardableResult
    public func send(_ text: String, images: [AgentImage] = [], receiptId: EntityID? = nil) throws -> EntityID {
        guard !closed else { throw CancellationError() }
        guard !isRunning else { throw AgentStoreError.busy }
        let images = images.map { AgentImage(mimeType: $0.mimeType, data: $0.data, id: $0.id ?? EntityID()) }
        let user = try store.appendCloudUserMessage(conversationId: conversation.id, text: text, images: images, receiptId: receiptId)
        begin { try await self.startTurn(user, images: images, receiptId: receiptId) }
        return user.id
    }

    public func retry(_ failed: Message) throws {
        guard !isRunning else { throw AgentStoreError.busy }
        if let previous = failed.agentRunId {
            if failed.agentMessageId?.hasSuffix(":failure") == true { _ = try store.writer.write { try failed.delete($0) } }
            begin {
                try await self.ensureOpen()
                var frame = self.frame()
                frame["type"] = "run.retry"
                frame["runId"] = previous.description
                let (started, frames) = try await self.startRun(frame, resendable: false)
                let user = try await self.store.writer.read { try AgentRunRecord.fetchOne($0, key: previous.description)?.userMessageId }
                return (try Self.runId(started), user, frames)
            }
        } else {
            guard let retry = try store.takeCloudRetry(failed: failed) else { throw AgentStoreError.cannotResume }
            begin { try await self.startTurn(retry.user, images: retry.images, receiptId: retry.receiptId) }
        }
    }

    public func clearQuota() {
        quota = nil
        imageQuota = nil
        isUnavailable = false
        onChange?()
    }

    public func stop() {
        stopping = true
        recovery?.task.cancel()
        recovery = nil
        if let runId {
            CloudExecution.cancelLocal(runId: runId.description)
            try? store.setCloudCancelPending(runId: runId.description, pending: true)
            Task {
                do {
                    _ = try await socket.rpc(runId: runId.description, actorId: store.actorId.description, operation: "cancel")
                    try store.setCloudCancelPending(runId: runId.description, pending: false)
                } catch {}
            }
        } else if let pendingRequest {
            Task { await socket.abandon(requestId: pendingRequest) }
        } else {
            starting?.cancel()
        }
    }

    public func sync() async {
        _ = try? await refresh()
    }

    public func resume() async {
        guard !closed else { return }
        guard sessionToken() != nil else { return }
        if let runId {
            await recover(runId)
        }
        guard !isRunning else { return }
        do {
            try await ensureOpen()
            cursor = nil
            let active = try await refresh()
            await flushPendingCards()
            guard let active, !isRunning else { return }
            await recover(active)
            isRunning = true
            onChange?()
            await follow(await socket.subscribe(runId: active, after: 0), runId: active)
            finish()
        } catch {}
    }

    private func recover(_ id: EntityID) async {
        guard !stopping else { return }
        if let recovery, recovery.runId == id { await recovery.task.value; return }
        recovery?.task.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await prepareResume?(id)
                guard !Task.isCancelled else { return }
                synchronizationError = nil
            } catch {
                guard !Task.isCancelled else { return }
                synchronizationError = switch error {
                case is SyncError: AgentFailure.text("localDataUnavailable")
                case is SyncWriteError, RelayError.membershipRemoved: AgentFailure.text("ledgerReadOnly")
                default: AgentFailure.text(describe(error))
                }
            }
            onChange?()
        }
        recovery = (id, task)
        await task.value
        if recovery?.runId == id { recovery = nil }
    }

    private func scheduleRecovery(_ id: EntityID) {
        Task {
            guard runId == id, isRunning, executionState?.phase == "waitingForSync" else { return }
            await recover(id)
        }
    }

    public func accepted(_ card: Message, expenseId: EntityID?, ledgerId: EntityID?, planId: EntityID? = nil) {
        queueCard(card.id, ["action": "accept", "expenseId": expenseId?.description, "ledgerId": ledgerId?.description, "planId": planId?.description]
            .compactMapValues { $0 })
    }

    public func receiptRecorded(_ receiptId: EntityID, expenseId: EntityID) {
        queueCard(receiptId, ["action": "recorded", "expenseId": expenseId.description])
    }

    public func dismissed(_ card: Message) {
        queueCard(card.id, ["action": "dismiss"])
    }

    private func queueCard(_ id: EntityID, _ action: [String: String]) {
        var pending = defaults.dictionary(forKey: Self.pendingCardsKey) as? [String: [String: String]] ?? [:]
        pending[id.description] = action
        defaults.set(pending, forKey: Self.pendingCardsKey)
        Task { await flushPendingCards() }
    }

    private func flushPendingCards() async {
        guard let token = sessionToken() else { return }
        for (id, action) in defaults.dictionary(forKey: Self.pendingCardsKey) as? [String: [String: String]] ?? [:] {
            guard let cardId = EntityID(id) else { continue }
            do {
                if action["action"] == "dismiss" {
                    try await relay.dismissCard(sessionToken: token, messageId: cardId)
                } else if action["action"] == "recorded", let expenseId = action["expenseId"].flatMap(EntityID.init) {
                    try await relay.recordReceipt(sessionToken: token, receiptId: cardId, expenseId: expenseId)
                } else {
                    try await relay.acceptCard(sessionToken: token, messageId: cardId, expenseId: action["expenseId"].flatMap(EntityID.init),
                                               ledgerId: action["ledgerId"].flatMap(EntityID.init), planId: action["planId"].flatMap(EntityID.init))
                }
            } catch RelayError.rejected, RelayError.gone {
            } catch {
                continue
            }
            var pending = defaults.dictionary(forKey: Self.pendingCardsKey) as? [String: [String: String]] ?? [:]
            pending[id] = nil
            defaults.set(pending, forKey: Self.pendingCardsKey)
        }
    }

    private func startTurn(_ user: Message, images: [AgentImage], receiptId: EntityID?) async throws -> (EntityID, EntityID?, AsyncStream<ServerFrame>) {
        try await ensureOpen()
        await flushPendingCards()
        var frame = frame()
        frame["type"] = "turn.start"
        frame["conversationId"] = conversation.id.description
        frame["messageId"] = user.id.description
        frame["text"] = user.text
        frame["receiptId"] = receiptId?.description
        if !images.isEmpty { frame["images"] = images.map { ["id": $0.id?.description ?? "", "mimeType": $0.mimeType, "base64": $0.data.base64EncodedString()] } }
        if let location = await prepareLocation?() { frame["location"] = location.socketValue }
        try Task.checkCancellation()
        let (started, frames) = try await startRun(frame, resendable: true)
        return (try Self.runId(started), user.id, frames)
    }

    private func startRun(_ frame: [String: any Sendable], resendable: Bool) async throws -> (ServerFrame, AsyncStream<ServerFrame>) {
        let requestId = UUID().uuidString
        pendingRequest = requestId
        defer { pendingRequest = nil }
        let response = try await socket.startRun(frame, requestId: requestId, resendable: resendable)
        pendingClientConfiguration = response.started.raw
        return response
    }

    private func frame() -> [String: any Sendable] {
        let env = context()
        var frame: [String: any Sendable] = ["env": ["locale": env.locale, "timeZone": env.timeZone, "actorId": env.actorId.description]]
        frame["displayName"] = env.displayName
        if case .home = scope { frame["defaultTargetId"] = defaultTargetId?.description }
        return frame
    }

    private static func runId(_ frame: ServerFrame) throws -> EntityID {
        guard let runId = frame.runId else { throw AgentStoreError.invalidMessage }
        return runId
    }

    private func begin(_ start: @escaping () async throws -> (EntityID, EntityID?, AsyncStream<ServerFrame>)) {
        stopping = false
        isRunning = true
        quota = nil
        onChange?()
        starting = Task {
            do {
                let (runId, userMessageId, frames) = try await start()
                if let userMessageId { try? store.startCloudRun(conversationId: conversation.id, userMessageId: userMessageId, runId: runId) }
                self.runId = runId
                if let config = pendingClientConfiguration {
                    pendingClientConfiguration = nil
                    try onClientRun?(config)
                }
                await follow(frames, runId: runId)
            } catch {
                _ = try? store.failCloudTurn(conversationId: conversation.id, error: describe(error))
            }
            finish()
        }
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case is CancellationError: return "aborted"
        case AgentSocketError.server(let code, let message, let plan, let resetsAt):
            switch code {
            case "imageQuotaExceeded":
                imageQuota = CloudQuota(isPro: plan == "pro", resetsAt: resetsAt.map { Date(timeIntervalSince1970: $0 / 1000) })
                return error.localizedDescription
            case "quotaExceeded":
                quota = CloudQuota(isPro: plan == "pro", resetsAt: resetsAt.map { Date(timeIntervalSince1970: $0 / 1000) })
                return plan == "pro" ? "quotaExceededPro" : "quotaExceeded"
            case "agentDisabled", "forbidden":
                isUnavailable = true
                return "unavailable"
            case "busy", "storageQuotaExceeded": return code
            default: return message.isEmpty ? code : message
            }
        case AgentSocketError.closed(4401), RelayError.unauthorized: return "unauthorized"
        case AgentSocketError.closed, RelayError.forbidden, RelayError.membershipRemoved:
            isUnavailable = true
            return "unavailable"
        case AgentSocketError.offline, RelayError.offline: return "offline"
        default: return error.localizedDescription
        }
    }

    private func ensureOpen() async throws {
        guard !closed else { throw CancellationError() }
        try await prepare?()
        guard !closed else { throw CancellationError() }
        guard !opened else { return }
        try await registerScope?()
        guard let token = sessionToken() else { throw RelayError.unauthorized }
        let server = try await relay.openConversation(sessionToken: token, scope: scope, id: conversation.id)
        guard !closed else { throw CancellationError() }
        guard let mirrored = try store.mirrorCloudConversation(server) else { throw ProposalError.ledgerUnavailable }
        opened = true
        let moved = mirrored.id != conversation.id
        conversation = mirrored
        if moved { onConversationChange?() }
    }

    @discardableResult
    private func refresh() async throws -> EntityID? {
        guard !closed else { throw CancellationError() }
        guard let token = sessionToken() else { return nil }
        let page = try await relay.messages(sessionToken: token, conversationId: conversation.id, after: cursor.map { $0 - 5_000 })
        guard !closed else { throw CancellationError() }
        try store.mirrorCloudMessages(conversationId: conversation.id, page.messages, activeRunId: page.activeRunId)
        if let next = page.cursor { cursor = max(cursor ?? next, next) }
        return page.activeRunId
    }

    private func follow(_ frames: AsyncStream<ServerFrame>, runId: EntityID) async {
        guard !closed else { return }
        var frames = frames
        var runId = runId
        while true {
            self.runId = runId
            var successor: EntityID?
            for await frame in frames {
                if frame.type == "run.settled" {
                    successor = frame.supersededBy
                    try? store.acknowledgeCloudCommands(runId: runId.description, through: Int.max)
                }
                else if frame.type == "run.state" {
                    struct StateFrame: Decodable { var state: CloudExecutionState }
                    if let state = try? JSONDecoder().decode(StateFrame.self, from: frame.raw).state {
                        let beganWaiting = state.phase == "waitingForSync"
                            && (executionState?.phase != "waitingForSync" || executionState?.runId != state.runId)
                        executionState = state
                        CloudExecution.received(state)
                        onChange?()
                        if beganWaiting { scheduleRecovery(runId) }
                    }
                }
                else if let event = frame.event { await handle(event, runId: runId, raw: frame.raw) }
            }
            var next = successor
            if next == nil, let active = try? await refresh() {
                if active == runId { try? await Task.sleep(for: .seconds(1)) }
                next = active
            }
            guard let next else { break }
            if next != runId {
                try? store.dropCloudStreams(conversationId: conversation.id)
                locationTasks.values.forEach { $0.cancel() }
                locationTasks.removeAll()
                locationResults.removeAll()
            }
            texts.removeAll()
            finished.removeAll()
            isCompacting = false
            draft = nil
            runId = next
            frames = await socket.subscribe(runId: next, after: 0)
        }
    }

    private func scheduleRefresh() {
        guard !refreshing else { return refreshAgain = true }
        refreshing = true
        Task {
            repeat {
                refreshAgain = false
                _ = try? await refresh()
            } while refreshAgain
            refreshing = false
            if clearDraftAfterRefresh {
                clearDraftAfterRefresh = false
                draft = nil
                onChange?()
            }
        }
    }

    private func handle(_ event: ServerFrame.Event, runId: EntityID, raw: Data) async {
        switch event.type {
        case "segment":
            guard let id = event.messageId, let segment = event.text, !finished.contains(id) else { return }
            let text = texts[id].map { $0 + "\n<next/>\n" + segment } ?? segment
            texts[id] = text
            guard let row = try? store.streamCloudText(conversationId: conversation.id, runId: runId, agentMessageId: id, text: text) else { return }
            guard row.isStreaming else {
                finished.insert(id)
                return
            }
            onChange?()
        case "message_end":
            if let id = event.entry?.id, finished.contains(id) { return }
            scheduleRefresh()
        case "tool_draft":
            guard let name = event.name else { return }
            let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
            let arguments = (object?["event"] as? [String: Any])?["arguments"]
            let payload = arguments.flatMap { $0 is NSNull ? nil : try? JSONSerialization.data(withJSONObject: $0) }
            toolName = name
            draft = CloudToolDraft(name: name, payload: payload.map { String(decoding: $0, as: UTF8.self) })
            clearDraftAfterRefresh = false
            onChange?()
        case "tool_start":
            toolName = event.name
            onChange?()
        case "tool_end":
            toolName = nil
            clearDraftAfterRefresh = draft != nil
            scheduleRefresh()
            onChange?()
        case "location_request":
            guard event.actorId == store.actorId.description, let callId = event.toolCallId,
                  let expiresAt = event.expiresAt, expiresAt > Date().timeIntervalSince1970 * 1000 else { return }
            if let result = locationResults[callId] {
                await socket.respondLocation(runId: runId, toolCallId: callId, actorId: store.actorId, location: result)
            } else if locationTasks[callId] == nil {
                locationTasks[callId] = Task { [weak self] in
                    guard let self else { return }
                    let result = await requestLocation?() ?? UserLocationContext(status: .unavailable)
                    guard !Task.isCancelled else { return }
                    locationResults[callId] = result
                    await socket.respondLocation(runId: runId, toolCallId: callId, actorId: store.actorId, location: result)
                    locationTasks[callId] = nil
                }
            }
        case "compaction_start", "compaction_end":
            isCompacting = event.type == "compaction_start"
            if !isCompacting { scheduleRefresh() }
            onChange?()
        default:
            break
        }
    }

    private func finish() {
        starting = nil
        stopping = false
        recovery?.task.cancel()
        recovery = nil
        locationTasks.values.forEach { $0.cancel() }
        locationTasks.removeAll()
        locationResults.removeAll()
        isRunning = false
        executionState = nil
        synchronizationError = nil
        runId = nil
        toolName = nil
        draft = nil
        clearDraftAfterRefresh = false
        isCompacting = false
        texts.removeAll()
        finished.removeAll()
        onChange?()
        onFinish?()
    }
}
