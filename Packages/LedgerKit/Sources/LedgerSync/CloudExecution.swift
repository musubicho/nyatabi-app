import AgentClient
import CryptoKit
import Foundation
import LedgerDomain
import LedgerPersistence
import OSLog
import Synchronization

public struct CloudExecutionState: Codable, Sendable {
    public var runId: String
    public var owner: String
    public var actorId: String
    public var epoch: Int
    public var phase: String
    public var leaseExpiresAt: Double
    public var checkpointSeq: Int
    public var requirementRevision: Int
    public var missing: [LedgerRequirement]
    public var error: String?
}

private struct CloudExecutionConfiguration: Decodable, Sendable {
    struct Scope: Decodable, Sendable {
        var kind: String
        var ledgerId: String?
        var defaultTargetId: String?
        var harness: HarnessScope { kind == "ledger" ? .ledger(id: ledgerId ?? "") : .home(defaultTargetId: defaultTargetId) }
    }
    var state: CloudExecutionState
    var conversationId: String
    var recover: Bool
    var model: AgentModel
    var memoryEnabled: Bool
    var env: HarnessEnvironment
    var scope: Scope
    var location: UserLocationContext?
}

private func jsonData(_ value: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
}

private struct ExecutionCommitReply: Decodable {
    var state: CloudExecutionState
}

/// Serializes durable commands even when multiple bridge callbacks are waiting on the network.
private actor CloudExecutionJournal {
    let runId: String
    let epoch: Int
    let store: LedgerStore
    let socket: AgentSocket
    var seq: Int
    var tail: Task<Data, Error>?

    init(state: CloudExecutionState, store: LedgerStore, socket: AgentSocket) {
        runId = state.runId; epoch = state.epoch; seq = state.checkpointSeq; self.store = store; self.socket = socket
    }

    func submit(_ command: Data) async throws -> Data {
        let previous = tail
        let task = Task {
            if let previous { _ = try await previous.value }
            return try await self.perform(command)
        }
        tail = task
        return try await task.value
    }

    private func perform(_ command: Data) async throws -> Data {
        try Task.checkCancellation()
        let next = seq + 1
        try store.stageCloudCommand(runId: runId, seq: next, epoch: epoch, payload: command)
        let response = try await socket.rpc(runId: runId, actorId: store.actorId.description, operation: "commit", epoch: epoch, seq: next, input: command)
        let reply = try JSONDecoder().decode(ExecutionCommitReply.self, from: response)
        try store.acknowledgeCloudCommands(runId: runId, through: reply.state.checkpointSeq)
        seq = reply.state.checkpointSeq
        guard reply.state.owner == "client", reply.state.epoch == epoch, reply.state.phase == "clientRunning" else {
            throw AgentSocketError.server(code: "staleExecution", message: "", plan: nil, resetsAt: nil)
        }
        let object = try JSONSerialization.jsonObject(with: response) as? [String: Any]
        return try jsonData(object?["result"] ?? NSNull())
    }

    func stop() { tail?.cancel() }
}

struct CloudExecutionTiming: Sendable {
    var renewInterval: Duration
    var leaseBudget: Duration
    var flushTimeout: Duration
    var handoffWait: Duration

    static let standard = CloudExecutionTiming(renewInterval: .seconds(10), leaseBudget: .seconds(35), flushTimeout: .seconds(5), handoffWait: .seconds(8))
}

/// Cloud's foreground executor. Ledger reads remain local; the server acknowledges every state transition.
@MainActor
public final class CloudExecution {
    private static var active: [String: CloudExecution] = [:]
    private static var recovering: [String: Task<Void, Error>] = [:]

    private let configuration: CloudExecutionConfiguration
    private let store: LedgerStore
    private let relay: RelayClient
    private let socket: AgentSocket
    private let sync: SyncEngine
    private let timing: CloudExecutionTiming
    private let token: String
    private let requestLocation: @MainActor @Sendable () async -> UserLocationContext
    private let journal: CloudExecutionJournal
    private var requirements: [String: Set<String>] = [:]
    private var observed: [String: Set<String>] = [:]
    private var revision: Int
    private var runtime: HarnessSession?
    private var task: Task<Void, Never>?
    private var renewal: Task<Void, Never>?
    private var yielded = false
    private var localReadFailure: String?

    private init(configuration: CloudExecutionConfiguration, store: LedgerStore, relay: RelayClient, socket: AgentSocket, sync: SyncEngine,
                 timing: CloudExecutionTiming, token: String, requestLocation: @escaping @MainActor @Sendable () async -> UserLocationContext) {
        self.configuration = configuration; self.store = store; self.relay = relay; self.socket = socket; self.sync = sync; self.timing = timing
        self.token = token
        self.requestLocation = requestLocation
        revision = configuration.state.requirementRevision
        journal = CloudExecutionJournal(state: configuration.state, store: store, socket: socket)
    }

    public static func start(_ data: Data, store: LedgerStore, relay: RelayClient, socket: AgentSocket, sync: SyncEngine, token: String,
                             requestLocation: @escaping @MainActor @Sendable () async -> UserLocationContext) throws {
        try start(data, store: store, relay: relay, socket: socket, sync: sync, token: token, requestLocation: requestLocation, timing: .standard)
    }

    static func start(_ data: Data, store: LedgerStore, relay: RelayClient, socket: AgentSocket, sync: SyncEngine, token: String,
                      requestLocation: @escaping @MainActor @Sendable () async -> UserLocationContext, timing: CloudExecutionTiming) throws {
        let configuration = try JSONDecoder().decode(CloudExecutionConfiguration.self, from: data)
        let state = configuration.state
        guard state.owner == "client", state.phase == "clientRunning", state.actorId == store.actorId.description, active[state.runId] == nil else { return }
        let execution = CloudExecution(configuration: configuration, store: store, relay: relay, socket: socket, sync: sync, timing: timing,
                                       token: token, requestLocation: requestLocation)
        active[state.runId] = execution
        execution.task = Task { await execution.run() }
    }

    public static func enteredBackground() async {
        let handoffs = active.values.compactMap { $0.yieldToServer() }
        guard let limit = active.values.map(\.timing.handoffWait).max() else { return }
        // Waits without cancelling: an undelivered handoff stays queued on the socket for the next connection.
        await within(limit) { for handoff in handoffs { await handoff.value } }
    }

    private static func within(_ limit: Duration, _ work: @escaping @Sendable () async -> Void) async {
        // A task group would still wait for `work`; awaiting Task.value ignores cancellation, so race two tasks and resume once.
        let resumed = Mutex(false)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let finish: @Sendable () -> Void = {
                if resumed.withLock({ done in defer { done = true }; return !done }) { continuation.resume() }
            }
            let worker = Task { await work(); finish() }
            Task { try? await Task.sleep(for: limit); worker.cancel(); finish() }
        }
    }

    private static let finalServerErrors: Set<String> = [
        "quotaExceeded", "imageQuotaExceeded", "storageQuotaExceeded", "forbidden", "invalid", "unauthorized",
        "agentDisabled", "aiConsentRequired", "aiConsentChanged",
    ]

    public static func received(_ state: CloudExecutionState) {
        guard state.owner != "client" || state.phase != "clientRunning" else { return }
        active[state.runId]?.stopLocal()
    }

    public static func cancelLocal(runId: String) {
        active[runId]?.stopLocal()
    }

    public static func cancelAllLocal() {
        for execution in active.values { execution.stopLocal() }
    }

    public static func shutdown() async {
        let executions = Array(active.values)
        let recoveries = Array(recovering.values)
        recoveries.forEach { $0.cancel() }
        for execution in executions {
            execution.yielded = true
            execution.task?.cancel()
            execution.renewal?.cancel()
            await execution.journal.stop()
            await execution.runtime?.cancel()
        }
        for execution in executions { await execution.task?.value }
        for task in recoveries { _ = try? await task.value }
    }

    private var runId: String { configuration.state.runId }
    private var actorId: String { store.actorId.description }
    private var epoch: Int { configuration.state.epoch }

    private func rpc(_ operation: String, input: Data? = nil, resendable: Bool = true) async throws -> Data {
        try await socket.rpc(runId: runId, actorId: actorId, operation: operation, epoch: epoch, input: input, resendable: resendable)
    }

    private func run() async {
        defer {
            renewal?.cancel()
            if Self.active[runId] === self { Self.active[runId] = nil }
        }
        renewal = Task { [weak self, timing] in
            var renewedAt = ContinuousClock.now
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: timing.renewInterval)
                    guard let self, !yielded else { return }
                    _ = try await rpc("renew", resendable: false)
                    renewedAt = .now
                } catch let AgentSocketError.server(code, _, _, _) where code == "staleExecution" {
                    self?.stopLocal()
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    if ContinuousClock.now - renewedAt >= timing.leaseBudget {
                        self?.yieldToServer()
                        return
                    }
                }
            }
        }
        do {
            // A restarted process yields to the server; it never overwrites an ambiguous local outbox entry.
            if try !store.pendingCloudCommands(runId: runId).isEmpty { yieldToServer(); return }
            let method = configuration.scope.kind == "ledger" ? "ledger" : "activeLedgers"
            let args = configuration.scope.ledgerId.map { [$0] } ?? []
            let initial = try readLedger(method: method, arguments: jsonData(args))
            try await record(initial.requirements, force: revision == 0)
            guard !yielded else { return }
            if relay.isSandbox { throw RelayError.sandbox }
            let transport = HarnessRelay(url: relay.baseURL.appending(path: "api/agent/model"), token: token, runId: runId, actorId: actorId, epoch: epoch)
            let runtime = try HarnessSession(model: configuration.model, apiKey: "cloud", relay: transport, memoryEnabled: configuration.memoryEnabled,
                ports: { [weak self] target, method, args in
                    guard let self else { throw CancellationError() }
                    return try await self.port(target: target, method: method, arguments: args)
                }, onRawEvent: { [weak self] event in
                    guard let self else { throw CancellationError() }
                    try await self.event(event)
                })
            self.runtime = runtime
            let result = try await runtime.runTurn(runID: runId, conversationID: configuration.conversationId, scope: configuration.scope.harness,
                recover: configuration.recover, environment: configuration.env, location: try configuration.location.map { try JSONEncoder().encode($0) })
            if !yielded {
                let outcome: [String: String] = switch result {
                case .complete: ["status": "complete"]
                case .aborted: ["status": "aborted"]
                case .failed(let error): ["status": "failed", "error": localReadFailure ?? error]
                }
                _ = try await rpc("finish", input: jsonData(outcome))
            }
        } catch {
            if !yielded, let localReadFailure {
                // A deterministic local read failure cannot be recovered by waiting for an empty manifest.
                do { _ = try await rpc("finish", input: jsonData(["status": "failed", "error": localReadFailure])) }
                catch { if !yielded { yieldToServer() } }
            } else if !yielded, case let AgentSocketError.server(code, _, _, _) = error,
                      code == "staleExecution" || Self.finalServerErrors.contains(code) {
                if code == "staleExecution" { stopLocal() }
                else {
                    do { _ = try await rpc("finish", input: jsonData(["status": "failed", "error": code])) }
                    catch { if !yielded { yieldToServer() } }
                }
            } else if !yielded {
                // The JS stack is gone after a transport failure; the server can still resume from the last ACK.
                yieldToServer()
            }
        }
        renewal?.cancel()
        await runtime?.close()
        runtime = nil
        if Self.active[runId] === self { Self.active[runId] = nil }
    }

    private func port(target: String, method: String, arguments: Data) async throws -> Data {
        guard !yielded else { throw CancellationError() }
        if target == "location" {
            return try JSONEncoder().encode(await requestLocation())
        }
        if target == "reader", ["ledgerFacts", "ledger", "activeLedgers"].contains(method) {
            let read = try readLedger(method: method, arguments: arguments)
            try await record(read.requirements)
            return read.value
        }
        if target == "reader", method == "profile" { return try store.harnessCall(target: target, method: method, arguments: arguments) }
        let args = try JSONSerialization.jsonObject(with: arguments) as? [Any] ?? []
        if target == "memory", method == "route" { return try await rpc("memory", input: jsonData(args.first ?? NSNull())) }
        if target == "store", ["sealContext", "checkpoint", "commitToolExecution", "queueMemoryJob"].contains(method) {
            return try await journal.submit(jsonData(["kind": "store", "method": method, "args": args]))
        }
        return try await rpc("read", input: jsonData(["target": target, "method": method, "args": args]))
    }

    private func readLedger(method: String, arguments: Data) throws -> CloudLedgerRead {
        do { return try store.cloudLedgerRead(method: method, arguments: arguments) }
        catch {
            localReadFailure = error is SyncWriteError ? "ledgerReadOnly" : "localDataUnavailable"
            Logger(subsystem: "dev.innei.musubicho", category: "cloud-execution")
                .error("Local ledger read failed for run \(self.runId, privacy: .public): \(String(describing: type(of: error)), privacy: .public)")
            throw error
        }
    }

    private func event(_ data: Data) async throws {
        guard !yielded else { throw CancellationError() }
        _ = try await rpc("event", input: data)
    }

    private func record(_ added: [LedgerRequirement], force: Bool = false) async throws {
        for item in added { observed[item.ledgerId, default: []].formUnion(item.actionIds) }
        var delta: [LedgerRequirement] = []
        for item in added {
            let known = requirements[item.ledgerId]
            let ids = Set(item.actionIds).subtracting(known ?? [])
            if known == nil || !ids.isEmpty { delta.append(LedgerRequirement(ledgerId: item.ledgerId, actionIds: ids.sorted())) }
        }
        guard force || !delta.isEmpty else { return }
        let next = revision + 1
        for batch in try Self.batches(delta, revision: next) {
            _ = try await journal.submit(jsonData(["kind": "requirements", "batch": JSONSerialization.jsonObject(with: batch)]))
        }
        revision = next
        for item in added { requirements[item.ledgerId, default: []].formUnion(item.actionIds) }
    }

    private static func batches(_ ledgers: [LedgerRequirement], revision: Int) throws -> [Data] {
        var merged: [String: Set<String>] = [:]
        for item in ledgers { merged[item.ledgerId, default: []].formUnion(item.actionIds) }
        let canonical: [[Any]] = merged.keys.sorted().map { [$0, merged[$0]!.sorted()] }
        let digest = SHA256.hash(data: try jsonData(canonical)).map { String(format: "%02x", $0) }.joined()
        var chunks: [[LedgerRequirement]] = []
        for id in merged.keys.sorted() {
            let ids = merged[id]!.sorted()
            if ids.isEmpty { chunks.append([LedgerRequirement(ledgerId: id, actionIds: [])]) }
            else {
                for offset in stride(from: 0, to: ids.count, by: 500) {
                    chunks.append([LedgerRequirement(ledgerId: id, actionIds: Array(ids[offset..<min(ids.count, offset + 500)]))])
                }
            }
        }
        if chunks.isEmpty { chunks = [[]] }
        return try chunks.enumerated().map { index, entries in
            try jsonData(["revision": revision, "index": index, "count": chunks.count, "digest": digest,
                          "ledgers": JSONSerialization.jsonObject(with: JSONEncoder().encode(entries))])
        }
    }

    private func stopLocal() {
        guard !yielded else { return }
        yielded = true
        renewal?.cancel()
        Task { await journal.stop(); await runtime?.cancel() }
    }

    @discardableResult
    private func yieldToServer() -> Task<Void, Never>? {
        guard !yielded else { return nil }
        stopLocal()
        let declared = observed.map { LedgerRequirement(ledgerId: $0.key, actionIds: $0.value.sorted()) }
        let sync = sync, limit = timing.flushTimeout
        return Task {
            if !declared.isEmpty { await Self.within(limit) { for item in declared { try? await sync.synchronize([item]) } } }
            _ = try? await rpc("handoff")
        }
    }

    /// Foreground recovery also runs when the original chat screen is no longer visible.
    public static func resumeAll(store: LedgerStore, relay: RelayClient, socket: AgentSocket, sync: SyncEngine, token: String) async {
        for id in (try? store.pendingCloudCancels()) ?? [] {
            do {
                _ = try await socket.rpc(runId: id, actorId: store.actorId.description, operation: "cancel")
                try store.setCloudCancelPending(runId: id, pending: false)
            } catch { return }
        }
        guard let conversations = try? await relay.conversations(sessionToken: token) else { return }
        for conversation in conversations {
            guard let id = conversation.activeRunId else { continue }
            try? await resume(runId: id.description, store: store, socket: socket, sync: sync)
        }
    }

    public static func resume(runId: String, store: LedgerStore, socket: AgentSocket, sync: SyncEngine) async throws {
        if let execution = active[runId] {
            guard execution.yielded else { return }
            // run.state arrives before the cancelled foreground executor has necessarily unwound.
            await execution.task?.value
        }
        let recovery: Task<Void, Error>
        if let existing = recovering[runId] { recovery = existing }
        else {
            recovery = Task {
                defer { recovering[runId] = nil }
                try await recover(runId: runId, store: store, socket: socket, sync: sync)
            }
            recovering[runId] = recovery
        }
        try await withTaskCancellationHandler { try await recovery.value } onCancel: { recovery.cancel() }
    }

    private static func recover(runId: String, store: LedgerStore, socket: AgentSocket, sync: SyncEngine) async throws {
        let data = try await socket.rpc(runId: runId, actorId: store.actorId.description, operation: "state")
        var config = try JSONDecoder().decode(CloudExecutionConfiguration.self, from: data)
        if config.state.owner == "client" {
            guard config.state.actorId == store.actorId.description else { return }
            let operation = config.state.leaseExpiresAt <= Date().timeIntervalSince1970 * 1000 ? "resume" : "handoff"
            let handed = try await socket.rpc(runId: runId, actorId: store.actorId.description, operation: operation, epoch: config.state.epoch)
            config = try JSONDecoder().decode(CloudExecutionConfiguration.self, from: handed)
        }
        guard config.state.phase == "waitingForSync" else { return }
        let method = config.scope.kind == "ledger" ? "ledger" : "activeLedgers"
        let args = config.scope.ledgerId.map { [$0] } ?? []
        var requirements = try store.cloudLedgerRead(method: method, arguments: jsonData(args)).requirements
        for missing in config.state.missing where !requirements.contains(where: { $0.ledgerId == missing.ledgerId }) {
            requirements += try store.cloudLedgerRead(method: "ledger", arguments: jsonData([missing.ledgerId])).requirements
        }
        // Preserve the original missing identities even if the local entity has since changed.
        try await sync.synchronize(requirements + config.state.missing)
        do {
            for batch in try batches(requirements, revision: config.state.requirementRevision + 1) {
                _ = try await socket.rpc(runId: runId, actorId: store.actorId.description, operation: "supply", input: batch)
            }
            _ = try await socket.rpc(runId: runId, actorId: store.actorId.description, operation: "resume")
        } catch let AgentSocketError.server(code, _, _, _) where code == "staleExecution" {
            // The server resumes a waiting run itself once the synced actions land, which can beat this supply.
            let latest = try await socket.rpc(runId: runId, actorId: store.actorId.description, operation: "state")
            guard try JSONDecoder().decode(CloudExecutionConfiguration.self, from: latest).state.phase != "waitingForSync" else {
                throw AgentSocketError.server(code: code, message: "", plan: nil, resetsAt: nil)
            }
        }
    }
}
