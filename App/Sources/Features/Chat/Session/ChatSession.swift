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
    var onPhotoProgress: ((EntityID, Double) -> Void)?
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
    var status: AgentStatus? {
        guard let status = runner.status else { return holdsNearbyDraft ? draftCard.map { .drafting($0) } : nil }
        guard let draftTool, status == .thinking || status == .tool(draftTool) else { return status }
        return draftCard.map { .drafting($0) } ?? .tool(draftTool)
    }

    var draftTool: String?
    var draftCard: Message?
    var holdsNearbyDraft = false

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
        return runner
    }

    private func bind() {
        Self.sessions.add(self)
        runner.onChange = { [weak self] in self?.onStreamingStateChange?() }
        runner.onConversationChange = { [weak self] in self?.onConversationChange?() }
        runner.onPhotoProgress = { [weak self] id, fraction in self?.onPhotoProgress?(id, fraction) }
        runner.onToolDraft = { [weak self] draft in
            if let draft { self?.showDraft(tool: draft.tool, payload: draft.payload) } else { self?.endDraft() }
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
    func send(_ text: String, images: [AgentImage] = [], files: [AgentFile] = [], places: [Candidate] = [], sources: [SharedSource] = [],
              answer: ChoiceAnswer? = nil) throws -> EntityID {
        if fake == nil {
            try requireAvailable()
            try followSource()
        }
        return try runner.send(text, images: images, files: files, places: places, sources: sources, answer: answer)
    }

    // Keeps the message while the consent check runs; sendHeld starts its turn once the check allows it.
    func hold(_ text: String, images: [AgentImage] = [], files: [AgentFile] = [], places: [Candidate] = [], sources: [SharedSource] = []) throws -> EntityID {
        if fake == nil {
            if let reason = AISource.unavailableReason { throw ChatSessionError.unavailable(reason) }
            try followSource()
        }
        return try runner.hold(text, images: images, files: files, places: places, sources: sources)
    }

    func sendHeld(messageId: EntityID) throws {
        try requireAvailable()
        try runner.sendHeld(messageId: messageId)
    }

    func declineHeld(messageId: EntityID) {
        runner.declineHeld(messageId: messageId)
    }

    func hasTurn(messageId: EntityID) -> Bool {
        (try? store.hasTurn(messageId: messageId)) ?? true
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

    func retryPhotos(messageId: EntityID) throws {
        try requireAvailable()
        try runner.retryPhotos(messageId: messageId)
    }

    func sendWithoutFailedPhotos(messageId: EntityID) throws {
        try requireAvailable()
        try runner.sendWithoutFailedPhotos(messageId: messageId)
    }

    func deleteUnsent(messageId: EntityID) throws {
        try runner.deleteUnsent(messageId: messageId)
    }

    func accept(_ proposal: Message, place: Candidate? = nil, plan: ProposalPlanChoice? = nil) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
        if proposal.kind == .repayment {
            try store.acceptRepayment(messageId: proposal.id, ledgerId: ledger.id)
            runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
            return
        }
        let expense = try store.acceptProposal(messageId: proposal.id, ledgerId: ledger.id, place: place, plan: plan)
        runner.accepted(proposal, expenseId: expense.id, ledgerId: scope.ledger == nil ? ledger.id : nil, planId: nil)
    }

    func acceptPlans(_ proposal: Message, selected: [Int]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
        let items = try PlanProposal.decode(proposal.payload ?? "").plans
        let plans = try store.acceptPlans(messageId: proposal.id, ledgerId: ledger.id, selected: selected)
        runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
        let resolved = PlanRouteLoader.places(for: (try? store.planRoute(messageId: proposal.id)) ?? PlanRoute())
        let attached = Dictionary(uniqueKeysWithValues: items.indices.compactMap { index in proposal.resolvedPlace("plans/\(index)/place").map { (index, $0) } })
        AcceptedPlaces.fill(plans, items: items, selected: selected, resolved: resolved, attached: attached, runId: proposal.agentRunId,
                            ledgerId: ledger.id, store: store)
    }

    func acceptPlanChanges(_ proposal: Message, selected: [Int]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
        let relocations = try store.acceptPlanChanges(messageId: proposal.id, ledgerId: ledger.id, selected: selected)
        runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
        AcceptedPlaces.relocate(relocations, ledgerId: ledger.id, store: store)
    }

    func acceptExpenseChanges(_ proposal: Message, selected: Set<Int>, leavingOut: [Int: Set<EntityID>] = [:]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
        try store.acceptExpenseChanges(messageId: proposal.id, ledgerId: ledger.id, selected: selected, leavingOut: leavingOut)
        runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
    }

    func undoExpenseChanges(_ proposal: Message) throws {
        try store.undoExpenseChanges(messageId: proposal.id)
    }

    func acceptExpenseBackfill(_ proposal: Message, entries: [ExpenseBackfillEntry]) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
        try store.acceptExpenseBackfill(messageId: proposal.id, ledgerId: ledger.id, entries: entries)
        runner.accepted(proposal, expenseId: nil, ledgerId: nil, planId: nil)
    }

    func undoExpenseBackfill(_ proposal: Message) throws {
        try store.undoExpenseBackfill(messageId: proposal.id)
    }

    func acceptBooking(_ proposal: Message) throws {
        guard let ledger = targetLedger(for: proposal) else { throw ProposalError.ledgerUnavailable(.noTargetLedger) }
        let hint = try BookingProposal.decode(proposal.payload ?? "").booking.place
        let (plan, expense) = try store.acceptBooking(messageId: proposal.id, ledgerId: ledger.id)
        runner.accepted(proposal, expenseId: expense?.id, ledgerId: nil, planId: plan.id)
        AcceptedPlaces.fill(booking: plan, hint: hint, attached: proposal.resolvedPlace("booking/place"), runId: proposal.agentRunId,
                            ledgerId: ledger.id, store: store)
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

    // Every row in one transaction; a new ledger in another currency gets its rates like a new-ledger card's.
    func acceptImport(_ proposal: Message) throws {
        let ledgerId = try store.acceptImport(messageId: proposal.id)
        runner.accepted(proposal, expenseId: nil, ledgerId: ledgerId, planId: nil)
        guard let ledger = try store.writer.read({ try Ledger.fetchOne($0, key: ledgerId.description) }),
              ledger.defaultCurrency != ledger.settlementCurrency else { return }
        Task.detached { [store] in
            guard let result = try? await ExchangeRateFetcher.fetch(settlement: ledger.settlementCurrency, currencies: [ledger.defaultCurrency]) else { return }
            try? store.setRates(ledgerId: ledger.id, result.rates, source: .fetched, asOf: result.asOf)
        }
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
