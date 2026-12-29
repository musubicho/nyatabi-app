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
    var onToolDraft: ((ToolDraftUpdate) -> Void)?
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
    private var stopReason: String?
    private var activeTextId: String?
    private var activeText = ""
    private var steps = AgentSteps()
    private var compacting = false
    private var reconnecting = false
    private var replyTask: ReplyBackgroundTask?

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
    }

    var isRunning: Bool { task != nil || uploading != nil }

    private var harnessScope: HarnessScope {
        switch scope {
        case .ledger(let ledger): .ledger(id: ledger.id.description)
        case .home: .home(defaultTargetId: defaultTargetId?.description)
        }
    }

    var status: AgentStatus? {
        guard isRunning, uploading == nil else { return nil }
        if reconnecting { return .reconnecting }
        if compacting { return .compacting }
        return steps.status ?? .thinking
    }

    func send(_ text: String, images: [AgentImage], files: [AgentFile] = [], places: [Candidate] = [], sources: [SharedSource] = [],
              answer: ChoiceAnswer? = nil) throws -> EntityID {
        try requireLedgerAccess()
        guard task == nil, uploading == nil else { throw AgentStoreError.busy(.runnerSend) }
        if cloud != nil, !images.isEmpty, answer == nil { return try sendPhotos(text, images: images, files: files, places: places, sources: sources) }
        let prepared = try store.beginAgentRun(conversationId: conversation.id, text: text, images: images, files: files, places: places, sources: sources,
                                               answer: answer)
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
        task?.cancel()
    }

    func enterBackground() {
        // Photos still uploading count as failed; their red ! offers Try Again when the user is back.
        uploading?.cancel()
        guard task != nil, replyTask?.isActive != true else { return }
        let background = BackgroundTask(name: "reply") { [weak self] in self?.stopForBackground() }
        Task {
            await task?.value
            background.end()
        }
    }

    private func stopForBackground() {
        stopReason = "backgroundStopped"
        task?.cancel()
    }

    func shutdown() async {
        uploading?.cancel()
        await uploading?.value
        task?.cancel()
        await runtime?.cancel()
        await task?.value
    }

    func run(_ prepared: PreparedAgentRun, recover: Bool = false) {
        let excludedLedgerIds = Set(access.lockedIds.map(\.description))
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
                while Date() < until { try await Task.sleep(for: .milliseconds(100)) }
            }
            #endif
            try Task.checkCancellation()
            let result = try await runtime.runTurn(runID: runId.description, conversationID: conversation.id.description,
                                                   scope: harnessScope, recover: recover,
                                                   environment: HarnessEnvironment(actorId: store.actorId.description, locale: .reply),
                                                   location: try JSONEncoder().encode(location), placeRefs: try store.placeRefs(runId: runId),
                                                   attachedFiles: try store.hasMessageFiles(conversationId: conversation.id))
            switch result {
            case .complete: outcome.status = .complete
            case .aborted: outcome.status = .aborted
            case .failed(let message):
                await NetworkDiagnostics.shared.record(.init("agent.run", operationID: runId.description), phase: "harnessFailed")
                outcome.errorText = message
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
        default: (error as? ServerCodedError)?.serverCode.map(AgentFailure.server) ?? NetworkFailure.message(error)
        }
    }

    private func makeSession(_ prepared: PreparedAgentRun, excludedLedgerIds: Set<String>) async throws -> HarnessSession {
        let runId = prepared.run.id
        let store = store, conversation = conversation, requestLocation = requestLocation, cloud = cloud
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
                if target == "reader", method == "appSettings" {
                    let ledgerId = (try JSONSerialization.jsonObject(with: arguments) as? [Any])?.first as? String
                    return try await MainActor.run { try SettingsRegistry.snapshot(ledgerId: ledgerId.flatMap { excludedLedgerIds.contains($0) ? nil : $0 }, store: store) }
                }
                if target == "operations", method == "run" {
                    return await OperationRegistry.port(arguments, store: store, excludedLedgerIds: excludedLedgerIds,
                                                        presenter: OperationPresenters.presenter(for: conversation.id))
                }
                if let cloud, let answer = try await cloud.port(target: target, method: method, arguments: arguments, runId: runId) {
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
            runtime = try HarnessSession(model: model, apiKey: apiKey, authorizeHTTPRequest: try await AIPrivacy.shared.requestAuthorization(),
                                         ports: ports, onUsage: onUsage, onEvent: onEvent)
        }
        return runtime
    }

    private func clearRun() {
        currentRunId = nil
        currentRun = nil
        task = nil
        activeTextId = nil
        activeText = ""
        steps = AgentSteps()
        compacting = false
        reconnecting = false
        onToolDraft?(.end)
    }

    private func settle(_ prepared: PreparedAgentRun, _ outcome: RunOutcome) {
        let runId = prepared.run.id
        var status = outcome.status, errorText = outcome.errorText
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
            steps.started(id: call.toolCallID, name: call.name, arguments: call.arguments, at: Date())
            onChange?()
        case .toolDraft(let name, let index, let arguments):
            onToolDraft?(.show(tool: name, payload: arguments.map { String(decoding: $0, as: UTF8.self) }, index: index))
        case .toolEnded(_, let id, let result, let isError):
            if let update = steps.ended(id: id, isError: isError, count: result.details["count"].flatMap(Self.count)) { onToolDraft?(update) }
            onChange?()
        case .messageStarted, .messageEnded, .settled: break
        }
        replyTask?.advance(status ?? .thinking)
    }
}

extension DeviceRunner {
    private static func count(_ value: AgentValue) -> Int? {
        guard case .number(let number) = value else { return nil }
        return NSDecimalNumber(decimal: number).intValue
    }

    func retry(_ assistant: Message) throws {
        try requireLedgerAccess()
        guard task == nil, uploading == nil else { throw AgentStoreError.busy(.runnerRetry) }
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
