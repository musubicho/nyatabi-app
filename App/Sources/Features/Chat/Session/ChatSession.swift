import AgentClient
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync

@MainActor
private final class RunnerHooks {
    var location: (@MainActor @Sendable () async -> UserLocationContext)?
    var runError: ((String) -> Void)?
    var continueFailure: ((String) -> Void)?
}

@MainActor
final class ChatSession {
    private static let sessions = NSHashTable<ChatSession>.weakObjects()

    static func shutdownAll() async {
        for session in sessions.allObjects { await session.runner.shutdown() }
    }

    static func enterBackground() {
        for session in sessions.allObjects { (session.runner as? DeviceRunner)?.enterBackground() }
    }
    let scope: ChatScope
    let store: LedgerStore
    private(set) var runner: AgentRunner
    var defaultTargetId: EntityID? {
        didSet { runner.defaultTargetId = defaultTargetId }
    }
    var onStreamingStateChange: (() -> Void)?
    var onConversationChange: (() -> Void)?
    private let hooks = RunnerHooks()
    var onRunError: ((String) -> Void)? {
        get { hooks.runError }
        set { hooks.runError = newValue }
    }
    var onLocationRequest: (@MainActor @Sendable () async -> UserLocationContext)? {
        get { hooks.location }
        set { hooks.location = newValue }
    }

    var conversation: Conversation { runner.conversation }
    var cloud: CloudAgent? { (runner as? DeviceRunner)?.cloud }
    var isStreaming: Bool { runner.isRunning }
    var isContinuing: Bool { runner.isContinuing }
    var onContinueFailure: ((String) -> Void)? {
        get { hooks.continueFailure }
        set { hooks.continueFailure = newValue }
    }
    var status: AgentStatus? {
        guard let status = runner.status else { return nil }
        guard let draftTool, status == .thinking || status == .tool(draftTool) else { return status }
        return draftCard.map { .drafting($0) } ?? .tool(draftTool)
    }

    var draftTool: String?
    var draftCard: Message?

    private var fake: FakeRunner? { runner as? FakeRunner }
    var fakeReply: String? { fake?.reply }
    var mockReply: ((EntityID) -> Void)? {
        get { fake?.mockReply }
        set { fake?.mockReply = newValue }
    }

    func finishMockReply() { fake?.finishMockReply() }

    init(scope: ChatScope, defaultTargetId: EntityID? = nil) throws {
        self.scope = scope
        store = AppServices.store
        self.defaultTargetId = defaultTargetId
        runner = try Self.makeRunner(scope: scope, defaultTargetId: defaultTargetId, store: store, hooks: hooks)
        bind()
    }

    init(fakeConversation conversation: Conversation, scope: ChatScope, reply: String, store: LedgerStore = AppServices.store) {
        self.store = store
        self.scope = scope
        runner = FakeRunner(conversation: conversation, reply: reply, store: store)
        bind()
    }

    private static func makeRunner(scope: ChatScope, defaultTargetId: EntityID?, store: LedgerStore, hooks: RunnerHooks) throws -> AgentRunner {
        let location: @MainActor @Sendable () async -> UserLocationContext = { [hooks] in
            await hooks.location?() ?? UserLocationContext(status: .unavailable)
        }
        let runner = try DeviceRunner(scope: scope, defaultTargetId: defaultTargetId, store: store, cloud: AISource.isCloud ? CloudAgent(store: store) : nil,
                                      requestLocation: location, report: { [hooks] in hooks.runError?($0) })
        runner.onContinueFailure = { [hooks] in hooks.continueFailure?($0) }
        return runner
    }

    private func bind() {
        Self.sessions.add(self)
        runner.onChange = { [weak self] in self?.onStreamingStateChange?() }
        runner.onConversationChange = { [weak self] in self?.onConversationChange?() }
        runner.onToolDraft = { [weak self] draft in
            if let draft { self?.showDraft(tool: draft.tool, payload: draft.payload) } else { self?.clearDraft() }
        }
    }

    func followSource() throws {
        guard fake == nil, AISource.isCloud != (cloud != nil), !isStreaming else { return }
        runner = try Self.makeRunner(scope: scope, defaultTargetId: defaultTargetId, store: store, hooks: hooks)
        bind()
        onConversationChange?()
        onStreamingStateChange?()
    }

    func resume() {
        try? followSource()
        runner.resume()
    }

    func syncCards() async {
        await runner.syncCards()
    }

    private func requireAvailable() throws {
        if let reason = AISource.unavailableReason { throw ChatSessionError.unavailable(reason) }
        guard AIPrivacy.shared.isAuthorized else { throw AIPrivacyError.required }
    }

    func targetLedger(for message: Message) -> Ledger? {
        if let ledger = scope.ledger { return ledger }
        guard let id = message.targetLedgerId else { return nil }
        return try? store.writer.read { try Ledger.fetchOne($0, key: id.description) }
    }

    @discardableResult
    func send(_ text: String, images: [AgentImage] = [], places: [Candidate] = [], sources: [SharedSource] = []) throws -> EntityID {
        if fake == nil {
            try requireAvailable()
            try followSource()
        }
        return try runner.send(text, images: images, places: places, sources: sources)
    }

    func recognizeReceipt(_ receipt: ReceiptStatus, note: String = "") throws {
        guard receipt.receipt.isUnprocessed, !receipt.hasProposal else { return }
        try requireAvailable()
        try followSource()
        try runner.recognizeReceipt(receipt, note: note)
    }

    func retry(_ assistant: Message) throws {
        try requireAvailable()
        try runner.retry(assistant)
    }

    func restart(_ user: Message, text: String? = nil, places: [Candidate]? = nil) throws {
        try requireAvailable()
        try followSource()
        try runner.restart(user, text: text, places: places)
    }

    func stop() {
        runner.stop()
    }

    func accept(_ proposal: Message, place: Candidate? = nil, plan: ProposalPlanChoice? = nil) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        if proposal.kind == .repayment {
            try store.acceptRepayment(messageId: proposal.id, ledgerId: ledger.id)
            runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
            return
        }
        let expense = try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: place, plan: plan)
        runner.accepted(proposal, expenseId: expense.id, ledgerId: scope.ledger == nil ? ledger.id : nil, planId: nil)
    }

    func saveReceiptExpense(_ draft: ExpenseDraft, receiptId: EntityID, cardId: EntityID?) async throws {
        await syncCards()
        if let card = try store.saveReceiptExpense(draft, receiptId: receiptId, cardId: cardId) {
            runner.accepted(card, expenseId: card.expenseId, ledgerId: nil, planId: nil)
        } else if let expenseId = try await store.writer.read({ try Receipt.fetchOne($0, key: receiptId.description)?.expenseId }) {
            runner.receiptRecorded(receiptId, expenseId: expenseId)
        }
    }

    func acceptPlans(_ proposal: Message, selected: [Int]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable }
        let items = try PlanProposal.decode(proposal.payload ?? "").plans
        let plans = try store.acceptPlans(messageId: proposal.id, ledgerId: ledger.id, selected: selected)
        runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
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
        runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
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
        runner.accepted(proposal, expenseId: expense?.id, ledgerId: nil, planId: plan.id)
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
        runner.accepted(proposal, expenseId: nil, ledgerId: ledger.id, planId: nil)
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
        runner.dismissed(proposal)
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
