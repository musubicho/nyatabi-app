import AgentClient
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

@MainActor
final class ChatSession {
    let scope: ChatScope
    let conversation: Conversation
    var defaultTargetId: EntityID?
    private let store = AppServices.store
    private var task: Task<Void, Never>?
    private var runtime: AgentSession?
    private var currentRunId: EntityID?
    private var activeTextId: String?
    private var activeText = ""
    private var lastFlush = Date.distantPast
    private(set) var streamingMessageId: EntityID?
    private(set) var streamingText = ""
    private(set) var toolStatus: String?
    var onStreamingUpdate: ((EntityID, String) -> Void)?
    var onStreamingStateChange: (() -> Void)?
    var onRunError: ((String) -> Void)?

    var isStreaming: Bool { task != nil }

    init(scope: ChatScope, defaultTargetId: EntityID? = nil) throws {
        self.scope = scope
        self.defaultTargetId = defaultTargetId
        conversation = try store.openConversation(scope: scope.conversationScope)
    }

    func targetLedger(for message: Message) -> Ledger? {
        if let ledger = scope.ledger { return ledger }
        guard let id = message.targetLedgerId else { return nil }
        return try? store.writer.read { try Ledger.fetchOne($0, key: id.description) }
    }

    @discardableResult
    func send(_ text: String, images: [AgentImage] = []) throws -> EntityID {
        guard task == nil else { throw AgentStoreError.busy }
        guard AgentSettings.load().isConfigured else { throw ChatSessionError.notConfigured }
        let prepared = try store.beginAgentRun(conversationId: conversation.id, text: text, images: images)
        run(prepared)
        return prepared.run.userMessageId
    }

    func recognizeReceipt(_ receipt: ReceiptStatus) throws {
        guard task == nil else { throw AgentStoreError.busy }
        guard receipt.receipt.expenseId == nil, !receipt.hasProposal else { return }
        guard AgentSettings.load().isConfigured, AgentSettings.load().readsImages else { throw ChatSessionError.notConfigured }
        if let runId = receipt.runId, ["failed", "aborted", "interrupted"].contains(receipt.runStatus ?? "") {
            do {
                if let prepared = try store.resumeAgentRun(runId: runId) { run(prepared); return }
            } catch AgentStoreError.cannotResume { }
        }
        run(try store.beginAgentRun(conversationId: conversation.id, text: "记这张小票", receiptId: receipt.receipt.id))
    }

    func retry(_ assistant: Message) throws {
        guard task == nil else { throw AgentStoreError.busy }
        guard AgentSettings.load().isConfigured else { throw ChatSessionError.notConfigured }
        guard let runId = assistant.agentRunId else {
            let user = try store.writer.read { db in
                try Message.filter(Column("conversationId") == conversation.id.description && Column("role") == "user" && Column("createdAt") < assistant.createdAt)
                    .order(Column("createdAt").desc).fetchOne(db)
            }
            guard let user else { throw AgentStoreError.cannotResume }
            try send(user.text)
            _ = try? store.writer.write { try assistant.delete($0) }
            return
        }
        if let prepared = try store.resumeAgentRun(runId: runId) { run(prepared) }
    }

    func stop() {
        task?.cancel()
    }

    func accept(_ proposal: Message, place: Candidate? = nil) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        if proposal.kind == .repayment { return try store.acceptRepayment(messageId: proposal.id, ledgerId: ledger.id) }
        try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: place)
    }

    func acceptLedger(_ proposal: Message, myName: String? = nil) throws -> Ledger {
        let ledger = try store.acceptLedgerProposal(messageId: proposal.id, myName: myName)
        guard ledger.defaultCurrency != ledger.settlementCurrency else { return ledger }
        Task.detached { [store] in
            guard let result = try? await ExchangeRateFetcher.fetch(settlement: ledger.settlementCurrency, currencies: [ledger.defaultCurrency]) else { return }
            try? store.setRates(ledgerId: ledger.id, result.rates, source: .fetched, asOf: result.asOf)
        }
        return ledger
    }

    func setTarget(_ proposal: Message, ledgerId: EntityID) throws {
        try store.setProposalTarget(messageId: proposal.id, ledgerId: ledgerId)
    }

    func dismiss(_ proposal: Message) {
        try? store.dismissProposal(messageId: proposal.id)
    }

    private func run(_ prepared: PreparedAgentRun) {
        let runId = prepared.run.id
        currentRunId = runId
        task = Task { [self, store, conversation, scope, defaultTargetId] in
            var status: AgentRunStatus = .failed
            var errorText: String?
            do {
                let settings = AgentSettings.load()
                let tools = try store.agentTools(for: scope)
                let fixedPrompt = AgentContextBuilder.systemPrompt(for: scope)
                var config = try settings.configuration(conversationId: conversation.id, systemPrompt: fixedPrompt)
                let configurationKey = try Self.configurationKey(model: config.model, systemPrompt: fixedPrompt, tools: tools)
                let compaction: ContextCompaction?
                if let plan = try store.contextCompactionPlan(prepared) {
                    compaction = try await AgentContextCompressor.compress(plan, settings: settings)
                } else { compaction = nil }
                try Task.checkCancellation()
                let request = try store.prepareContext(prepared, configurationKey: configurationKey, systemPrompt: fixedPrompt, compaction: compaction,
                    middleware: Self.contextMiddleware(store: store, scope: scope, defaultTargetId: defaultTargetId, runId: runId))
                config.systemPrompt = request.systemPrompt
                var hooks = AgentHooks()
                hooks.prepareNextTurn = { _ in
                    let next = try store.prepareContext(prepared, configurationKey: configurationKey,
                                                        systemPrompt: fixedPrompt, afterTools: true,
                                                        middleware: [ContextMiddleware(id: "memory") { try store.memoryContributions($0) }])
                    return AgentTurnUpdate(messages: next.snapshot.entries.map(\.message))
                }
                let runtime = try AgentSession(configuration: config, snapshot: request.snapshot, tools: tools, hooks: [hooks],
                    checkpoint: { checkpoint in try store.saveAgentCheckpoint(checkpoint) },
                    onEvent: { [weak self] event in
                        guard let self else { throw CancellationError() }
                        try await self.handleEvent(event)
                    })
                self.runtime = runtime
                let result: AgentRunResult
                result = try await runtime.continue(runID: runId.description)
                switch result {
                case .complete: status = .complete
                case .aborted: status = .aborted
                case .failed(let message): errorText = message
                }
            } catch is CancellationError {
                status = .aborted
            } catch {
                errorText = error.localizedDescription
            }
            await runtime?.close()
            runtime = nil
            if let activeTextId, !activeText.isEmpty {
                try? store.updateAgentText(conversationId: conversation.id, runId: runId,
                                           messageId: activeTextId, text: activeText)
            }
            do {
                try store.finishAgentRun(conversationId: conversation.id, runId: runId, status: status, error: errorText)
                if status == .complete { AgentMemoryExtractor.shared.start() }
            } catch {
                try? store.finishAgentRun(conversationId: conversation.id, runId: runId, status: .failed,
                                          error: error.localizedDescription)
                onRunError?("无法保存 Agent 运行结果：" + error.localizedDescription)
            }
            currentRunId = nil
            task = nil
            activeTextId = nil
            activeText = ""
            streamingMessageId = nil
            toolStatus = nil
            onStreamingStateChange?()
        }
        onStreamingStateChange?()
    }

    static func configurationKey(model: AgentModel, systemPrompt: String, tools: [AgentTool]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let modelKey = String(decoding: try encoder.encode(model), as: UTF8.self)
        let toolKey = try tools.map { tool in
            tool.name + "\n" + tool.description + "\n" + String(decoding: try encoder.encode(tool.parameters), as: UTF8.self)
        }.joined(separator: "\n")
        return modelKey + "\n" + systemPrompt + "\n" + toolKey
    }

    private func handleEvent(_ event: AgentEvent) throws {
        guard event.run.conversationID == conversation.id.description,
              let runId = EntityID(event.run.runID), currentRunId == runId else { throw AgentStoreError.staleRun }
        switch event.kind {
        case .textDelta(let id, let delta):
            if activeTextId != id {
                activeTextId = id
                activeText = ""
                lastFlush = .distantPast
            }
            activeText += delta
            if Date().timeIntervalSince(lastFlush) > 0.3 {
                try store.updateAgentText(conversationId: conversation.id, runId: runId, messageId: id, text: activeText)
                lastFlush = Date()
            }
            if let message = try store.writer.read({ db in
                try Message.filter(Column("conversationId") == conversation.id.description && Column("agentMessageId") == id).fetchOne(db)
            }) {
                streamingMessageId = message.id
                streamingText = activeText
                onStreamingUpdate?(message.id, activeText)
            }
        case .messageEnded:
            if let id = streamingMessageId {
                streamingMessageId = nil
                onStreamingUpdate?(id, activeText)
            }
        case .toolStarted(let call):
            toolStatus = switch call.name {
            case "propose_ledger": "正在生成新账本卡片…"
            case "propose_repayment": "正在生成还款卡片…"
            default: "正在生成记账卡片…"
            }
            onStreamingStateChange?()
        case .toolEnded:
            toolStatus = nil
            onStreamingStateChange?()
        case .messageStarted, .settled: break
        }
    }

}

private enum ChatSessionError: LocalizedError {
    case notConfigured
    var errorDescription: String? { "未配置 AI 服务" }
}
