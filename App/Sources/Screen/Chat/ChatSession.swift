import AgentClient
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync

enum AgentStatus: Equatable {
    case thinking, compacting
    case working(String)
}

@MainActor
final class ChatSession {
    let scope: ChatScope
    private(set) var conversation: Conversation
    var defaultTargetId: EntityID? {
        didSet { cloud?.defaultTargetId = defaultTargetId }
    }
    private(set) var cloud: CloudChat?
    let store: LedgerStore
    private var task: Task<Void, Never>?
    private var runtime: HarnessSession?
    private var currentRunId: EntityID?
    private var activeTextId: String?
    private var activeText = ""
    private var localToolName: String?
    private var localCompacting = false
    var onStreamingStateChange: (() -> Void)?
    var onRunError: ((String) -> Void)?
    var onConversationChange: (() -> Void)?
    var onLocationRequest: (@MainActor @Sendable () async -> UserLocationContext)?
    private(set) var fakeReply: String?

    var isStreaming: Bool {
        if mockReply != nil { return mockStreaming }
        return cloud?.isRunning ?? (task != nil)
    }
    var status: AgentStatus? {
        guard isStreaming else { return nil }
        if let error = cloud?.synchronizationError { return .working(error) }
        if cloud?.executionState?.phase == "waitingForSync" { return .working(String(localized: "Waiting for this device to sync…")) }
        if cloud?.executionState?.phase == "handoffPending" { return .working(String(localized: "Continuing in Cloud…")) }
        if cloud?.isCompacting ?? localCompacting { return .compacting }
        if let name = cloud?.toolName ?? localToolName { return .working(Self.toolStatus(name)) }
        if cloud?.isConnected == false { return .working(String(localized: "Connecting…")) }
        return .thinking
    }

    init(scope: ChatScope, defaultTargetId: EntityID? = nil) throws {
        self.scope = scope
        store = AppServices.store
        self.defaultTargetId = defaultTargetId
        (cloud, conversation) = try Self.open(scope: scope, defaultTargetId: defaultTargetId)
        bindCloud()
    }

    var mockReply: ((EntityID) -> Void)?
    private var mockStreaming = false

    func finishMockReply() {
        mockStreaming = false
        onStreamingStateChange?()
    }

    init(fakeConversation conversation: Conversation, scope: ChatScope, reply: String, store: LedgerStore = AppServices.store) {
        self.store = store
        self.scope = scope
        self.conversation = conversation
        fakeReply = reply
    }

    private static func open(scope: ChatScope, defaultTargetId: EntityID?) throws -> (CloudChat?, Conversation) {
        let store = AppServices.store
        guard AISource.isCloud else { return (nil, try store.openConversation(scope: scope.conversationScope)) }
        let cloud = try CloudChat(store: store, relay: AppServices.relay, socket: AppServices.agentSocket, scope: scope.conversationScope,
                                  sessionToken: { AISource.sessionToken }, context: AISource.cloudContext)
        cloud.defaultTargetId = defaultTargetId
        cloud.prepare = { try await AIPrivacy.shared.require(); await CloudImporter.shared.prepare() }
        cloud.registerScope = {
            if case .ledger(let ledger) = scope { try await AppServices.sync.registerForCloud(ledgerId: ledger.id) }
        }
        return (cloud, cloud.conversation)
    }

    private func bindCloud() {
        cloud?.onClientRun = { [weak self] data in
            guard let token = AISource.sessionToken else { throw RelayError.unauthorized }
            try CloudExecution.start(data, store: AppServices.store, relay: AppServices.relay, socket: AppServices.agentSocket, token: token,
                requestLocation: { [weak self] in await self?.onLocationRequest?() ?? UserLocationContext(status: .unavailable) })
        }
        cloud?.prepareResume = { id in
            try await CloudExecution.resume(runId: id.description, store: AppServices.store, socket: AppServices.agentSocket, sync: AppServices.sync)
        }
        cloud?.prepareLocation = { await ChatLocationProvider.shared.automatic() }
        cloud?.requestLocation = { [weak self] in
            await self?.onLocationRequest?() ?? UserLocationContext(status: .unavailable)
        }
        cloud?.onChange = { [weak self] in self?.onStreamingStateChange?() }
        cloud?.onFinish = { [weak self] in
            Task {
                await BillingModel.shared.refresh()
                self?.onStreamingStateChange?()
            }
        }
        cloud?.onConversationChange = { [weak self] in
            guard let self, let cloud = self.cloud else { return }
            conversation = cloud.conversation
            onConversationChange?()
        }
    }

    func followSource() throws {
        guard fakeReply == nil, AISource.isCloud != (cloud != nil), !isStreaming else { return }
        (cloud, conversation) = try Self.open(scope: scope, defaultTargetId: defaultTargetId)
        bindCloud()
        onConversationChange?()
        onStreamingStateChange?()
    }

    func resume() {
        try? followSource()
        guard let cloud else { return }
        Task { if await AIPrivacy.shared.allowsCloud() { await cloud.resume() } }
    }

    func syncCards() async {
        await cloud?.sync()
    }

    private static func toolStatus(_ name: String) -> String {
        switch name {
        case "propose_ledger": String(localized: "Preparing the new trip…")
        case "propose_repayment": String(localized: "Preparing the repayment…")
        case "propose_plans": String(localized: "Planning the itinerary…")
        case "propose_plan_changes": String(localized: "Updating the plans…")
        case "propose_booking": String(localized: "Preparing the booking…")
        case "read_reference_conversation": String(localized: "Reading the home chat…")
        case "get_current_location": String(localized: "Finding nearby places…")
        case "query_expenses": String(localized: "Searching expenses…")
        case "get_expense": String(localized: "Reading expense details…")
        case "calculate": String(localized: "Calculating…")
        default: String(localized: "Preparing the expense…")
        }
    }

    func targetLedger(for message: Message) -> Ledger? {
        if let ledger = scope.ledger { return ledger }
        guard let id = message.targetLedgerId else { return nil }
        return try? store.writer.read { try Ledger.fetchOne($0, key: id.description) }
    }

    @discardableResult
    func send(_ text: String, images: [AgentImage] = []) throws -> EntityID {
        if let fakeReply { return try fakeSend(text, reply: fakeReply) }
        if let reason = AISource.unavailableReason { throw ChatSessionError.unavailable(reason) }
        guard AIPrivacy.shared.isAuthorized else { throw AIPrivacyError.required }
        try followSource()
        if let cloud { return try cloud.send(text, images: images) }
        guard task == nil else { throw AgentStoreError.busy }
        let prepared = try store.beginAgentRun(conversationId: conversation.id, text: text, images: images)
        run(prepared)
        return prepared.run.userMessageId
    }

    func recognizeReceipt(_ receipt: ReceiptStatus) throws {
        guard task == nil else { throw AgentStoreError.busy }
        guard receipt.receipt.isUnprocessed, !receipt.hasProposal else { return }
        if let reason = AISource.unavailableReason { throw ChatSessionError.unavailable(reason) }
        guard AIPrivacy.shared.isAuthorized else { throw AIPrivacyError.required }
        try followSource()
        if let cloud {
            let image = try store.receiptImage(id: receipt.receipt.id, original: false)
            try cloud.send(String(localized: "Record this receipt"), images: [AgentImage(mimeType: "image/jpeg", data: image)], receiptId: receipt.receipt.id)
            return
        }
        if let runId = receipt.runId, ["failed", "aborted", "interrupted"].contains(receipt.runStatus ?? "") {
            do {
                if let prepared = try store.resumeAgentRun(runId: runId) { run(prepared, recover: true); return }
            } catch AgentStoreError.cannotResume { }
        }
        run(try store.beginAgentRun(conversationId: conversation.id, text: String(localized: "Record this receipt"), receiptId: receipt.receipt.id))
    }

    func retry(_ assistant: Message) throws {
        if let reason = AISource.unavailableReason { throw ChatSessionError.unavailable(reason) }
        guard AIPrivacy.shared.isAuthorized else { throw AIPrivacyError.required }
        if let cloud { return try cloud.retry(assistant) }
        guard task == nil else { throw AgentStoreError.busy }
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
        if let prepared = try store.resumeAgentRun(runId: runId) { run(prepared, recover: true) }
    }

    func stop() {
        if let cloud { return cloud.stop() }
        task?.cancel()
    }

    func accept(_ proposal: Message, place: Candidate? = nil, plan: ProposalPlanChoice? = nil) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        if proposal.kind == .repayment {
            try store.acceptRepayment(messageId: proposal.id, ledgerId: ledger.id)
            cloud?.accepted(proposal, expenseId: nil, ledgerId: nil)
            return
        }
        let expense = try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: place, plan: plan)
        cloud?.accepted(proposal, expenseId: expense.id, ledgerId: scope.ledger == nil ? ledger.id : nil)
    }

    func saveReceiptExpense(_ draft: ExpenseDraft, receiptId: EntityID, cardId: EntityID?) async throws {
        await syncCards()
        if let card = try store.saveReceiptExpense(draft, receiptId: receiptId, cardId: cardId) {
            cloud?.accepted(card, expenseId: card.expenseId, ledgerId: nil)
        } else if let cloud, let expenseId = try await store.writer.read({ try Receipt.fetchOne($0, key: receiptId.description)?.expenseId }) {
            cloud.receiptRecorded(receiptId, expenseId: expenseId)
        }
    }

    func acceptPlans(_ proposal: Message, selected: [Int]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        let items = try PlanProposal.decode(proposal.payload ?? "").plans
        let plans = try store.acceptPlans(messageId: proposal.id, ledgerId: ledger.id, selected: selected)
        cloud?.accepted(proposal, expenseId: nil, ledgerId: nil)
        let indices = Set(selected).sorted().filter(items.indices.contains)
        let resolved = PlanRouteLoader.places(for: (try? store.planRoute(messageId: proposal.id)) ?? PlanRoute())
        Task { [store] in
            var missed = 0
            for (plan, index) in zip(plans, indices) {
                guard let place = items[index].place else { continue }
                let match = if let hit = resolved[index] { hit } else {
                    PlaceMatching.confident(await PlaceSearch.search(hint: PlaceHint(name: place.name, area: place.area), ledgerId: ledger.id, occurredAt: Date()))
                }
                guard let match else { missed += 1; continue }
                guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: plan.id.description) }),
                      current.deletedAt == nil, current.placeId == nil else { continue }
                _ = try? store.savePlan(id: plan.id, current.draft, place: match, endPlace: nil)
            }
            Self.reportMissedPlaces(missed)
        }
    }

    func acceptPlanChanges(_ proposal: Message, selected: [Int]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        let relocations = try store.acceptPlanChanges(messageId: proposal.id, ledgerId: ledger.id, selected: selected)
        cloud?.accepted(proposal, expenseId: nil, ledgerId: nil)
        Task { [store] in
            var missed = 0
            for relocation in relocations {
                let found = await PlaceSearch.search(hint: PlaceHint(name: relocation.location), ledgerId: ledger.id, occurredAt: Date())
                guard let match = PlaceMatching.confident(found) else { missed += 1; continue }
                guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: relocation.planId.description) }),
                      current.deletedAt == nil else { continue }
                _ = try? store.savePlan(id: current.id, current.draft, place: match, endPlace: nil)
            }
            Self.reportMissedPlaces(missed)
        }
    }

    private static func reportMissedPlaces(_ count: Int) {
        guard count > 0 else { return }
        Toast.show(String(localized: "Couldn't find \(count) places"), detail: String(localized: "Add them from the trip map."))
    }

    func acceptBooking(_ proposal: Message) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        let hint = try BookingProposal.decode(proposal.payload ?? "").booking.place
        let (plan, expense) = try store.acceptBooking(messageId: proposal.id, ledgerId: ledger.id)
        cloud?.accepted(proposal, expenseId: expense?.id, ledgerId: nil, planId: plan.id)
        guard let hint else { return }
        Task { [store] in
            let found = await PlaceSearch.search(hint: hint, ledgerId: ledger.id, occurredAt: Date())
            guard let match = PlaceMatching.confident(found) else { return Self.reportMissedPlaces(1) }
            guard let current = try? await store.writer.read({ try Plan.fetchOne($0, key: plan.id.description) }),
                  current.deletedAt == nil else { return }
            _ = try? store.savePlan(id: current.id, current.draft, place: match, endPlace: nil)
        }
    }

    func acceptLedger(_ proposal: Message, myName: String? = nil) throws -> Ledger {
        let ledger = try store.acceptLedgerProposal(messageId: proposal.id, myName: myName)
        cloud?.accepted(proposal, expenseId: nil, ledgerId: ledger.id)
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
        cloud?.dismissed(proposal)
    }

    private func run(_ prepared: PreparedAgentRun, recover: Bool = false) {
        let runId = prepared.run.id
        currentRunId = runId
        task = Task { [self, store, conversation, scope, defaultTargetId] in
            let permission = AIPrivacy.shared.register { [weak self] in self?.stop() }
            defer { AIPrivacy.shared.unregister(permission) }
            var status: AgentRunStatus = .failed
            var errorText: String?
            do {
                let (model, apiKey) = try await LocalAgent.credentials(conversationId: conversation.id)
                let runtime = try HarnessSession(model: model, apiKey: apiKey, authorizeHTTPRequest: try await AIPrivacy.shared.requestAuthorization(), ports: { target, method, arguments in
                    if target == "location", method == "request" {
                        let location = await self.onLocationRequest?() ?? UserLocationContext(status: .unavailable)
                        return try JSONEncoder().encode(location)
                    }
                    return try store.harnessCall(target: target, method: method, arguments: arguments)
                }, onUsage: { record in
                    try? store.recordUsage(runId: runId, kind: record.kind, input: record.usage.input, cacheRead: record.usage.cacheRead,
                                           cacheWrite: record.usage.cacheWrite, output: record.usage.output ?? 0,
                                           requestInput: record.request.input, requestCacheRead: record.request.cacheRead,
                                           requestCacheWrite: record.request.cacheWrite, searches: record.searches, cold: record.cold,
                                           costUSD: record.cost, ttftMs: record.ttftMs, durationMs: record.durationMs)
                }, onEvent: { [weak self] event in
                    guard let self else { throw CancellationError() }
                    switch event {
                    case .agent(let agentEvent): try await self.handleEvent(agentEvent)
                    case .compaction(let started): await self.setCompacting(started)
                    case .ledgerDraft, .planDraft: break
                    }
                })
                self.runtime = runtime
                let harnessScope: HarnessScope = switch scope {
                case .ledger(let ledger): .ledger(id: ledger.id.description)
                case .home: .home(defaultTargetId: defaultTargetId?.description)
                }
                let location = recover ? nil : await ChatLocationProvider.shared.automatic()
                try Task.checkCancellation()
                let result = try await runtime.runTurn(runID: runId.description, conversationID: conversation.id.description,
                                                       scope: harnessScope, recover: recover,
                                                       environment: HarnessEnvironment(actorId: store.actorId.description, locale: .reply),
                                                       location: try location.map { try JSONEncoder().encode($0) })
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
            LocalAgent.recover(from: errorText)
            do {
                try store.finishAgentRun(conversationId: conversation.id, runId: runId, status: status, error: errorText)
            } catch {
                try? store.finishAgentRun(conversationId: conversation.id, runId: runId, status: .failed,
                                          error: error.localizedDescription)
                onRunError?(String(localized: "Couldn't save this reply: \(error.localizedDescription)"))
            }
            currentRunId = nil
            task = nil
            activeTextId = nil
            activeText = ""
            localToolName = nil
            localCompacting = false
            onStreamingStateChange?()
        }
        onStreamingStateChange?()
    }

    private func fakeSend(_ text: String, reply: String) throws -> EntityID {
        guard task == nil else { throw AgentStoreError.busy }
        let turn = try store.appendUserTurn(conversationId: conversation.id, text: text)
        if let mockReply {
            mockStreaming = true
            onStreamingStateChange?()
            mockReply(turn.assistant.id)
            return turn.user.id
        }
        task = Task { [self, store] in
            try? await Task.sleep(for: .seconds(2))
            try? store.updateAssistantTurn(messageId: turn.assistant.id, text: reply, status: .complete)
            task = nil
            onStreamingStateChange?()
        }
        onStreamingStateChange?()
        return turn.user.id
    }

    private func setCompacting(_ compacting: Bool) {
        localCompacting = compacting
        onStreamingStateChange?()
    }

    private func handleEvent(_ event: AgentEvent) throws {
        guard event.run.conversationID == conversation.id.description,
              let runId = EntityID(event.run.runID), currentRunId == runId else { throw AgentStoreError.staleRun }
        switch event.kind {
        case .segment(let id, _, let segment):
            activeText = activeTextId == id ? activeText + "\n<next/>\n" + segment : segment
            activeTextId = id
            try store.updateAgentText(conversationId: conversation.id, runId: runId, messageId: id, text: activeText)
        case .toolStarted(let call):
            localToolName = call.name
            onStreamingStateChange?()
        case .toolEnded:
            localToolName = nil
            onStreamingStateChange?()
        case .messageStarted, .messageEnded, .settled: break
        }
    }

}

private enum ChatSessionError: LocalizedError {
    case unavailable(String)
    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        }
    }
}
