import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync

@MainActor
final class CloudRunner: AgentRunner {
    let chat: CloudChat
    var onChange: (() -> Void)?
    var onConversationChange: (() -> Void)?
    var onToolDraft: ((_ draft: (tool: String, payload: String?)?) -> Void)?
    private var shownDraft: CloudToolDraft?
    var defaultTargetId: EntityID? {
        didSet { chat.defaultTargetId = defaultTargetId }
    }

    init(scope: ChatScope, defaultTargetId: EntityID?, requestLocation: @escaping @MainActor @Sendable () async -> UserLocationContext) throws {
        let store = AppServices.store, sync = AppServices.sync, socket = AppServices.agentSocket
        chat = try CloudChat(store: store, relay: AppServices.relay, socket: AppServices.agentSocket, scope: scope.conversationScope,
                             sessionToken: { AISource.sessionToken }, context: AISource.cloudContext)
        self.defaultTargetId = defaultTargetId
        chat.defaultTargetId = defaultTargetId
        chat.prepare = {
            guard !AppServices.isRestoring, try !store.backupRecoveryPending() else { throw RelayError.unauthorized }
            try await AIPrivacy.shared.require()
            await CloudImporter.shared.prepare()
        }
        chat.registerScope = {
            if case .ledger(let ledger) = scope { try await sync.registerForCloud(ledgerId: ledger.id) }
        }
        chat.onClientRun = { data in
            guard !AppServices.isRestoring else { throw CancellationError() }
            guard let token = AISource.sessionToken else { throw RelayError.unauthorized }
            try CloudExecution.start(data, store: store, relay: AppServices.relay, socket: socket,
                                     sync: sync, token: token, requestLocation: requestLocation)
        }
        chat.prepareResume = { id in
            try await CloudExecution.resume(runId: id.description, store: store, socket: socket, sync: sync)
        }
        chat.prepareLocation = { await ChatLocationProvider.shared.automatic() }
        chat.requestLocation = requestLocation
        chat.onChange = { [weak self] in
            guard let self else { return }
            if chat.draft == shownDraft {
                onChange?()
            } else {
                shownDraft = chat.draft
                onToolDraft?(chat.draft.map { ($0.name, $0.payload) })
            }
        }
        chat.onFinish = { [weak self] in
            Task {
                await BillingModel.shared.refresh()
                self?.onChange?()
            }
        }
        chat.onConversationChange = { [weak self] in self?.onConversationChange?() }
    }

    var conversation: Conversation { chat.conversation }
    var isRunning: Bool { chat.isRunning }

    var status: AgentStatus? {
        guard isRunning else { return nil }
        if let error = chat.synchronizationError { return .working(error) }
        if chat.executionState?.phase == "waitingForSync" { return .working(String(localized: "Waiting for this device to sync…")) }
        if chat.executionState?.phase == "handoffPending" { return .working(String(localized: "Continuing in Cloud…")) }
        if chat.isCompacting { return .compacting }
        if let name = chat.toolName { return .tool(name) }
        if !chat.isConnected { return .working(String(localized: "Connecting…")) }
        return .thinking
    }

    func send(_ text: String, images: [AgentImage]) throws -> EntityID {
        try chat.send(text, images: images)
    }

    func recognizeReceipt(_ receipt: ReceiptStatus) throws {
        let pages = try AppServices.store.receiptImages(id: receipt.receipt.id, original: false)
        try chat.send(String(localized: "Record this receipt"), images: pages.map { AgentImage(mimeType: "image/jpeg", data: $0) }, receiptId: receipt.receipt.id)
    }

    func retry(_ assistant: Message) throws { try chat.retry(assistant) }
    func stop() { chat.stop() }
    func shutdown() async { await chat.shutdown() }

    func resume() {
        Task { [chat] in if await AIPrivacy.shared.allowsCloud() { await chat.resume() } }
    }

    func syncCards() async { await chat.sync() }

    func accepted(_ card: Message, expenseId: EntityID?, ledgerId: EntityID?, planId: EntityID?) {
        chat.accepted(card, expenseId: expenseId, ledgerId: ledgerId, planId: planId)
    }

    func dismissed(_ card: Message) { chat.dismissed(card) }

    func receiptRecorded(_ receiptId: EntityID, expenseId: EntityID) {
        chat.receiptRecorded(receiptId, expenseId: expenseId)
    }
}
