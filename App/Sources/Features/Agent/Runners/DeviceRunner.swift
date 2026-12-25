import AppDiagnostics
import AgentClient
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor
final class DeviceRunner: AgentRunner {
    let conversation: Conversation
    var defaultTargetId: EntityID?
    var onChange: (() -> Void)?
    var onConversationChange: (() -> Void)?
    var onToolDraft: ((_ draft: (tool: String, payload: String?)?) -> Void)?
    private let scope: ChatScope
    typealias PhotoUploader = @Sendable (EntityID, @escaping @Sendable (EntityID, Double) -> Void) async -> Bool

    let store: LedgerStore
    private let access: LedgerAccess
    private let requestLocation: @MainActor @Sendable () async -> UserLocationContext
    let report: (String) -> Void
    let cloud: CloudAgent?
    let photoUploader: PhotoUploader?
    var uploading: Task<Void, Never>?
    var onPhotoProgress: ((EntityID, Double) -> Void)?
    private var task: Task<Void, Never>?
    private var runtime: HarnessSession?
    private var currentRunId: EntityID?
    private var currentRun: AgentRunRecord?
    private var handingOff = false
    private var stopReason: String?
    private var settled: Task<Void, Never>?
    private var activeTextId: String?
    private var activeText = ""
    private var toolCall: AgentToolCall?
    private var compacting = false
    private var reconnecting = false
    private var replyTask: ReplyBackgroundTask?
    private var excludedLedgerIds: Set<String> = []

    func requireLedgerAccess() throws {
        // A chat started from Home quotes the Home chat; while other ledgers stay locked, the quote is withheld from the model instead.
        let ids = scope.ledger.map { Set([$0.id]) } ?? access.protectedIds
        guard ids.isDisjoint(with: access.lockedIds) else {
            throw LedgerAccessError.locked
        }
    }

    init(scope: ChatScope, defaultTargetId: EntityID?, store: LedgerStore, cloud: CloudAgent? = nil,
         requestLocation: @escaping @MainActor @Sendable () async -> UserLocationContext, report: @escaping (String) -> Void,
         photoUploader: PhotoUploader? = nil, access: LedgerAccess = .shared) throws {
        self.scope = scope
        self.cloud = cloud
        self.photoUploader = photoUploader
        self.defaultTargetId = defaultTargetId
        self.store = store
        self.access = access
        self.requestLocation = requestLocation
        self.report = report
        conversation = try store.openConversation(scope: scope.conversationScope)
        settled = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .capsuleSettled) { self?.onChange?() }
        }
    }

    private var remoteRun: AgentRunRecord? { try? store.handedOffRuns().first { $0.conversationId == conversation.id } }

    private var pausedRun: AgentRunRecord? { try? store.pausedAgentRun(conversationId: conversation.id) }

    var isRunning: Bool { task != nil || uploading != nil || remoteRun != nil || pausedRun != nil }

    var isContinuing: Bool { task != nil && pausedRun != nil }

    var onContinueFailure: ((String) -> Void)?

    private var harnessScope: HarnessScope {
        switch scope {
        case .ledger(let ledger): .ledger(id: ledger.id.description)
        case .home: .home(defaultTargetId: defaultTargetId?.description)
        }
    }

    var status: AgentStatus? {
        guard isRunning, uploading == nil, pausedRun == nil else { return nil }
        if reconnecting { return .reconnecting }
        if compacting { return .compacting }
        if let toolCall { return .tool(toolCall.name, arguments: toolCall.arguments) }
        return .thinking
    }

    func send(_ text: String, images: [AgentImage], places: [Candidate] = [], sources: [SharedSource] = [], answer: ChoiceAnswer? = nil) throws -> EntityID {
        try requireLedgerAccess()
        guard task == nil, uploading == nil else { throw AgentStoreError.busy(.runnerSend) }
        if cloud != nil, !images.isEmpty, answer == nil { return try sendPhotos(text, images: images, places: places, sources: sources) }
        let prepared = try store.beginAgentRun(conversationId: conversation.id, text: text, images: images, places: places, sources: sources, answer: answer)
        run(prepared)
        return prepared.run.userMessageId
    }

    func restart(_ user: Message, text: String?, places: [Candidate]?) throws {
        try requireLedgerAccess()
        guard task == nil, uploading == nil else { throw AgentStoreError.busy(.runnerRestart) }
        run(try store.restartTurn(conversationId: conversation.id, userMessageId: user.id, text: text, places: places))
    }

    func stop() {
        if let uploading {
            uploading.cancel()
            return
        }
        if (task == nil || pausedRun != nil), let remote = remoteRun {
            task?.cancel()
            Task { await CloudCapsules.cancel(remote) }
            return
        }
        if let paused = pausedRun {
            task?.cancel()
            try? store.finishAgentRun(conversationId: conversation.id, runId: paused.id, status: .aborted)
            onChange?()
            return
        }
        task?.cancel()
    }

    func enterBackground() {
        // Photos still uploading count as failed; their red ! offers Try Again when the user is back.
        uploading?.cancel()
        guard task != nil, replyTask?.isActive != true else { return }
        let background = BackgroundTask(name: "reply") { [weak self] in self?.stopForBackground() }
        Task {
            if await !handOff() { await task?.value }
            background.end()
        }
    }

    private func stopForBackground() {
        stopReason = cloud != nil && !AccountModel.shared.cloudSync ? "backgroundStoppedLocal" : "backgroundStopped"
        task?.cancel()
    }

    // The server finishes the turn from a capsule; the run stays `running` here until CloudCapsules replays the result.
    private func handOff() async -> Bool {
        guard let cloud, let run = currentRun, task != nil, (try? store.canHandOff(conversationId: conversation.id)) == true else { return false }
        handingOff = true
        defer { handingOff = false }
        await runtime?.cancel()
        await task?.value
        let snapshot: Data
        do { snapshot = try store.handOff(runId: run.id, excludingLedgerIds: excludedLedgerIds) } catch {
            await NetworkDiagnostics.shared.record(.init("agent.handoff", operationID: run.id.description), phase: "failed", error: error)
            try? store.finishAgentRun(conversationId: conversation.id, runId: run.id, status: .failed, error: "backgroundStopped")
            onChange?()
            return false
        }
        do {
            try await cloud.handOff(run: run, scope: harnessScope, snapshot: snapshot)
            onChange?()
            return true
        } catch let error as RelayError where error.refusesCapsule {
            await NetworkDiagnostics.shared.record(.init("agent.handoff", operationID: run.id.description), phase: "refused", error: error)
            try? store.replayCapsule(runId: run.id, ops: Data("[]".utf8), status: "failed", reason: "backgroundStopped")
            try? store.finishAgentRun(conversationId: conversation.id, runId: run.id, status: .failed, error: "backgroundStopped")
            onChange?()
            return false
        } catch {
            await NetworkDiagnostics.shared.record(.init("agent.handoff", operationID: run.id.description), phase: "uncertain", error: error)
            // The server may have started it; CloudCapsules settles the marker (404 means it never arrived).
            onChange?()
            return true
        }
    }

    func shutdown() async {
        settled?.cancel()
        uploading?.cancel()
        await uploading?.value
        task?.cancel()
        await runtime?.cancel()
        await task?.value
    }

    func run(_ prepared: PreparedAgentRun, recover: Bool = false) {
        excludedLedgerIds = Set(access.lockedIds.map(\.description))
        let excludedLedgerIds = self.excludedLedgerIds
        let runId = prepared.run.id
        currentRunId = runId
        currentRun = prepared.run
        stopReason = nil
        let protected = scope.ledger.map { access.protectedIds.contains($0.id) } ?? !access.protectedIds.isEmpty
        replyTask = ReplyBackgroundTask.begin(title: scope.ledger?.name ?? String(localized: "Home chat"), hidesDetails: protected) { [weak self] in self?.stop() }
        task = Task { [self] in
            await NetworkDiagnostics.$operationID.withValue(runId.description) {
                let permission = AIPrivacy.shared.register { [weak self] in self?.stop() }
                defer { AIPrivacy.shared.unregister(permission) }
                let outcome = await perform(prepared, recover: recover, excludedLedgerIds: excludedLedgerIds)
                await runtime?.close()
                runtime = nil
                settle(prepared, outcome)
            }
        }
        onChange?()
    }

    private struct RunOutcome {
        var status: AgentRunStatus = .failed
        var errorText: String?
        var boundary: AgentExecutionBoundary?
    }

    private func perform(_ prepared: PreparedAgentRun, recover: Bool, excludedLedgerIds: Set<String>) async -> RunOutcome {
        let runId = prepared.run.id
        var outcome = RunOutcome()
        do {
            let runtime = try await makeSession(prepared, excludedLedgerIds: excludedLedgerIds)
            self.runtime = runtime
            let location = await ChatLocationProvider.shared.automatic()
            // Name-only place searches for this message's cards start around here; see RunLocation.
            try? store.recordRunLocation(runId: runId, location)
            #if DEBUG
            let hold = UserDefaults.standard.double(forKey: "debug-reply-delay")
            if !recover, hold > 0 {
                let until = Date().addingTimeInterval(hold)
                while Date() < until, !handingOff { try await Task.sleep(for: .milliseconds(100)) }
                if handingOff { throw CancellationError() }
            }
            #endif
            try Task.checkCancellation()
            let result = try await runtime.runTurn(runID: runId.description, conversationID: conversation.id.description,
                                                   scope: harnessScope, recover: recover,
                                                   environment: HarnessEnvironment(actorId: store.actorId.description, locale: .reply),
                                                   location: try JSONEncoder().encode(location), placeRefs: try store.placeRefs(runId: runId))
            switch result {
            case .complete: outcome.status = .complete
            case .aborted: outcome.status = .aborted
            case .failed(let message):
                await NetworkDiagnostics.shared.record(.init("agent.run", operationID: runId.description), phase: "harnessFailed")
                outcome.errorText = message
            case .requiresExecutionLocation(let required): outcome.boundary = required
            }
        } catch is CancellationError {
            outcome.status = .aborted
        } catch {
            await NetworkDiagnostics.shared.record(.init("agent.run", operationID: runId.description), phase: "failed", error: error)
            outcome.errorText = Self.failureText(error)
        }
        return outcome
    }

    private static func failureText(_ error: Error) -> String {
        switch error {
        case RelayError.network(let code): "transportError:\(code)"
        case RelayError.offline: "transportError:-1009"
        case let error as NetworkFailure: "transportError:\(error.code)"
        case let error as URLError: "transportError:\(error.code.rawValue)"
        case RelayError.unauthorized, RelayError.notSignedIn, RelayError.recoveryPending, RelayError.missingCredential: "unauthorized"
        default: NetworkFailure.message(error)
        }
    }

    private func makeSession(_ prepared: PreparedAgentRun, excludedLedgerIds: Set<String>) async throws -> HarnessSession {
        let runId = prepared.run.id
        let store = store, conversation = conversation, scope = scope, requestLocation = requestLocation, cloud = cloud
        let ports: HarnessSession.Ports = { target, method, arguments in
            try await NetworkDiagnostics.$operationID.withValue(runId.description) {
                if target == "location", method == "request" {
                    return try JSONEncoder().encode(await requestLocation())
                }
                if target == "footprint", method == "recall" {
                    return try await FootprintRecall.live(arguments)
                }
                if target == "nearby", method == "search" {
                    return try await NearbySearch.live(arguments, conversationId: conversation.id.description, runId: runId.description)
                }
                if let cloud, let answer = try await cloud.port(target: target, method: method, arguments: arguments, runId: runId,
                                                              ledgerId: scope.ledger?.id, excludingLedgerIds: excludedLedgerIds) {
                    return answer
                }
                return try store.harnessCall(target: target, method: method, arguments: arguments, excludingLedgerIds: excludedLedgerIds)
            }
        }
        let onEvent: @Sendable (HarnessEvent) async throws -> Void = { [weak self] event in
            guard let self else { throw CancellationError() }
            switch event {
            case .agent(let agentEvent): try await self.handleEvent(agentEvent)
            case .compaction(let started): await self.setCompacting(started)
            case .memoryUsed(let memories): await cloud?.memoriesUsed(memories)
            case .retrying: await self.setReconnecting(true)
            case .ledgerDraft, .planDraft, .receiptDraft, .expenseDraft: break
            }
        }
        let onUsage: @Sendable (HarnessUsage) async -> Void = { record in
            guard DeveloperMode.isEnabled else { return }
            try? store.recordUsage(runId: runId, kind: record.kind, input: record.usage.input, cacheRead: record.usage.cacheRead,
                                   cacheWrite: record.usage.cacheWrite, output: record.usage.output ?? 0,
                                   requestInput: record.request.input, requestCacheRead: record.request.cacheRead,
                                   requestCacheWrite: record.request.cacheWrite, searches: record.searches, cold: record.cold,
                                   costUSD: record.cost, ttftMs: record.ttftMs, durationMs: record.durationMs,
                                   prompt: record.prompt.map(UsagePrompt.withoutSystem), response: record.response)
        }
        let runtime: HarnessSession
        if let cloud {
            runtime = try await cloud.session(runId: runId, conversationId: conversation.id, turnId: prepared.run.userMessageId, ports: ports,
                                              onUsage: onUsage, onEvent: onEvent)
        } else {
            let (model, apiKey) = try await LocalAgent.credentials(conversationId: conversation.id)
            runtime = try HarnessSession(model: model, apiKey: apiKey, authorizeHTTPRequest: try await AIPrivacy.shared.requestAuthorization(), ports: ports,
                                         onUsage: onUsage, onEvent: onEvent)
        }
        return runtime
    }

    private func clearRun() {
        currentRunId = nil
        currentRun = nil
        task = nil
        activeTextId = nil
        activeText = ""
        toolCall = nil
        compacting = false
        reconnecting = false
        onToolDraft?(nil)
    }

    private func settle(_ prepared: PreparedAgentRun, _ outcome: RunOutcome) {
        let runId = prepared.run.id
        var status = outcome.status, errorText = outcome.errorText
        if handingOff {
            replyTask?.finish(success: true)
            replyTask = nil
            clearRun()
            return
        }
        if let boundary = outcome.boundary, !Task.isCancelled {
            do { try store.pauseAgentRun(boundary, generation: store.executionGeneration(runId: runId)) } catch {
                Task { await NetworkDiagnostics.shared.record(.init("agent.pause", operationID: runId.description), phase: "failed", error: error) }
                report(NetworkFailure.message(error))
            }
            replyTask?.finish(success: true)
            replyTask = nil
            clearRun()
            onChange?()
            return
        }
        if let stopReason {
            status = .failed
            errorText = stopReason
        }
        if let cloud, let text = errorText { errorText = cloud.failure(text) }
        LocalAgent.recover(from: errorText)
        do {
            try store.finishAgentRun(conversationId: conversation.id, runId: runId, status: status, error: errorText)
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("agent.settle", operationID: runId.description), phase: "failed", error: error) }
            try? store.finishAgentRun(conversationId: conversation.id, runId: runId, status: .failed,
                                      error: NetworkFailure.message(error))
            report(String(localized: "Couldn't save this reply: \(NetworkFailure.message(error))"))
        }
        let run = prepared.run, ledgerId = scope.ledger?.id, final = status, reply = replyTask
        replyTask = nil
        Task {
            if final == .complete, UIApplication.shared.applicationState != .active { await PushNotifications.shared.replyReady() }
            let finishing = cloud.map { _ in BackgroundTask(name: "finish-turn") }
            reply?.finish(success: ReplyBackgroundTask.succeeded(final))
            await cloud?.finish(conversationId: conversation.id, run: run, status: final, ledgerId: ledgerId)
            finishing?.end()
        }
        clearRun()
    }

    private func setReconnecting(_ value: Bool) {
        guard reconnecting != value else { return }
        reconnecting = value
        replyTask?.advance(status ?? .thinking)
        onChange?()
    }

    private func setCompacting(_ started: Bool) {
        compacting = started
        replyTask?.advance(status ?? .thinking)
        onChange?()
    }

    private func handleEvent(_ event: AgentEvent) throws {
        guard event.run.conversationID == conversation.id.description,
              let runId = EntityID(event.run.runID), currentRunId == runId else { throw AgentStoreError.staleRun(.eventRun) }
        switch event.kind {
        case .messageStarted, .messageEnded, .toolEnded, .settled: break
        case .segment, .toolDraft, .toolStarted: setReconnecting(false)
        }
        switch event.kind {
        case .segment(let id, _, let segment):
            activeText = activeTextId == id ? activeText + "\n<next/>\n" + segment : segment
            activeTextId = id
            try store.updateAgentText(conversationId: conversation.id, runId: runId, messageId: id, text: activeText)
        case .toolStarted(let call):
            toolCall = call
            onChange?()
        case .toolDraft(let name, let arguments):
            onToolDraft?((name, arguments.map { String(decoding: $0, as: UTF8.self) }))
        case .toolEnded:
            toolCall = nil
            onToolDraft?(nil)
        case .messageStarted, .messageEnded, .settled: break
        }
        replyTask?.advance(status ?? .thinking)
    }
}

private extension RelayError {
    var refusesCapsule: Bool {
        switch self {
        case .tooLarge, .unauthorized, .notSignedIn, .recoveryPending, .missingCredential, .forbidden, .sandbox, .rejected: true
        default: false
        }
    }
}

extension DeviceRunner {
    func retry(_ assistant: Message) throws {
        try requireLedgerAccess()
        guard task == nil, uploading == nil else { throw AgentStoreError.busy(.runnerRetry) }
        if assistant.kind == .executionLocation, let runId = assistant.agentRunId {
            task = Task { [self] in
                do {
                    let generation = try store.executionGeneration(runId: runId)
                    let boundary = try JSONDecoder().decode(AgentExecutionBoundary.self, from: Data((assistant.payload ?? "").utf8))
                    if boundary.location == "client" {
                        guard let token = AISource.sessionToken, cloud != nil else { throw RelayError.notSignedIn }
                        let config = try await AppServices.relay.agentConfig(sessionToken: token)
                        try store.requireExecutionModel(runId: runId, model: config.model)
                        let claimed = try await AppServices.relay.claimCapsule(sessionToken: token, runId: runId, deviceId: store.actorId, generation: generation)
                        try Task.checkCancellation()
                        try store.replayCapsule(runId: runId, ops: claimed.ops, status: "claimed", reason: nil)
                        let prepared = try store.resumeExecutionRun(runId: runId, generation: claimed.generation)
                        task = nil
                        run(prepared, recover: true)
                    } else {
                        guard let cloud, try store.canHandOff(conversationId: conversation.id) else { throw RelayError.forbidden }
                        let snapshot = try store.handOff(runId: runId, excludingLedgerIds: Set(access.lockedIds.map(\.description)))
                        guard let paused = pausedRun else { throw AgentStoreError.staleRun(.handOffPaused) }
                        try await cloud.handOff(run: paused, scope: harnessScope, snapshot: snapshot)
                        try Task.checkCancellation()
                        try store.continueExecutionInCloud(runId: runId)
                        task = nil
                        CloudCapsules.resume()
                    }
                } catch {
                    task = nil
                    await NetworkDiagnostics.shared.record(.init("agent.continue", operationID: runId.description), phase: "failed", error: error)
                    if !Task.isCancelled { (onContinueFailure ?? report)(NetworkFailure.message(error)) }
                }
                onChange?()
            }
            onChange?()
            return
        }
        guard let runId = assistant.agentRunId else {
            let user = try store.writer.read { [conversation] db in
                try Message.filter(Column("conversationId") == conversation.id.description && Column("role") == "user" && Column("createdAt") < assistant.createdAt)
                    .order(Column("createdAt").desc).fetchOne(db)
            }
            guard let user else { throw AgentStoreError.cannotResume(.retryNoUserMessage) }
            _ = try send(user.text, images: [], places: user.places, sources: user.sources)
            _ = try? store.writer.write { try assistant.delete($0) }
            return
        }
        if let prepared = try store.resumeAgentRun(runId: runId) { run(prepared, recover: true) }
    }
}
