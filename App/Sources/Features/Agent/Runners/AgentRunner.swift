import AgentClient
import Foundation
import LedgerDomain
import LedgerPersistence

// What happens to the reply's draft cards. A call shows or updates the card at its place among the cards it creates; a card call
// that failed drops its own card; the end of a script or the run ends them all. A card call that worked leaves its card for the
// stored card to take over.
enum ToolDraftUpdate: Equatable {
    case show(tool: String, payload: String?, index: Int)
    case drop(index: Int)
    case end
}

enum AgentStatus: Equatable {
    case thinking, compacting, reconnecting
    case working(String, progress: AgentProgress? = nil)
    case drafting(Message)

    var title: String? {
        if case .working(let title, _) = self { return title }
        return nil
    }

    var progress: AgentProgress? {
        if case .working(_, let progress) = self { return progress }
        return nil
    }

    // While the model writes a repl call the script is being written, not run.
    static func writing(_ name: String) -> AgentStatus {
        name == "repl" ? .working(String(localized: "Writing a script…")) : tool(name)
    }

    static func tool(_ name: String, arguments: AgentValue? = nil) -> AgentStatus {
        if name == "search_chat_history", let terms = searchTerms(arguments) {
            return .working(String(localized: "Searching earlier messages for “\(terms)”…"))
        }
        let text = switch name {
        case "propose_expense": String(localized: "Preparing the expense…")
        case "propose_expense_changes": String(localized: "Preparing the changes…")
        case "propose_action": String(localized: "Preparing an action…")
        case "propose_import": String(localized: "Preparing the import…")
        case "propose_settings_change": String(localized: "Preparing the settings change…")
        case "show_card": String(localized: "Preparing a card…")
        case "feedback": String(localized: "Writing the report…")
        case "read_file": String(localized: "Reading the file…")
        case "propose_ledger": String(localized: "Preparing the new trip…")
        case "propose_repayment": String(localized: "Preparing the repayment…")
        case "propose_plans": String(localized: "Planning the itinerary…")
        case "propose_plan_changes": String(localized: "Updating the plans…")
        case "propose_booking": String(localized: "Preparing the booking…")
        case "search_chat_history": String(localized: "Searching earlier messages…")
        case "read_chat_history": String(localized: "Reading earlier messages…")
        case "get_current_location": String(localized: "Finding nearby places…")
        case "search_nearby_places": String(localized: "Searching nearby…")
        case "read_footprint", "footprint_places", "propose_backfill": String(localized: "Checking your footprint…")
        case "query_expenses": String(localized: "Searching expenses…")
        case "get_expense": String(localized: "Reading expense details…")
        case "read_expenses": String(localized: "Reading expenses…")
        case "calculate": String(localized: "Calculating…")
        case "ask_place", "ask_date", "ask_people": String(localized: "Preparing a question…")
        case "repl", "poll": String(localized: "Running code…")
        default: String(localized: "Working…")
        }
        return .working(text)
    }

    private static func searchTerms(_ arguments: AgentValue?) -> String? {
        guard case .array(let values)? = arguments?["queries"] else { return nil }
        let queries = values.compactMap { value -> String? in
            guard case .string(let query) = value else { return nil }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : String(trimmed.prefix(30))
        }
        guard !queries.isEmpty else { return nil }
        return queries.prefix(3).formatted(.list(type: .or))
    }
}

@MainActor
protocol AgentRunner: AnyObject {
    var conversation: Conversation { get }
    var isRunning: Bool { get }
    var status: AgentStatus? { get }
    var defaultTargetId: EntityID? { get set }
    var onChange: (() -> Void)? { get set }
    var onConversationChange: (() -> Void)? { get set }
    var onToolDraft: ((ToolDraftUpdate) -> Void)? { get set }

    func send(_ text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource], answer: ChoiceAnswer?) throws -> EntityID
    func retry(_ assistant: Message) throws
    func restart(_ user: Message, text: String?, places: [Candidate]?) throws
    func stop()
    func shutdown() async
    func resume()
    func syncCards() async
    func accepted(_ card: Message, expenseId: EntityID?, ledgerId: EntityID?, planId: EntityID?)
    func dismissed(_ card: Message)
    var onPhotoProgress: ((EntityID, Double) -> Void)? { get set }
    func retryPhotos(messageId: EntityID) throws
    func sendWithoutFailedPhotos(messageId: EntityID) throws
    func deleteUnsent(messageId: EntityID) throws
    func hold(_ text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource]) throws -> EntityID
    func sendHeld(messageId: EntityID) throws
    func declineHeld(messageId: EntityID)
}

extension AgentRunner {
    var onPhotoProgress: ((EntityID, Double) -> Void)? {
        get { nil }
        set {}
    }
    func retryPhotos(messageId: EntityID) throws {}
    func sendWithoutFailedPhotos(messageId: EntityID) throws {}
    func deleteUnsent(messageId: EntityID) throws {}
    func hold(_ text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource]) throws -> EntityID {
        try send(text, images: images, files: files, places: places, sources: sources, answer: nil)
    }
    func sendHeld(messageId: EntityID) throws {}
    func declineHeld(messageId: EntityID) {}
    func shutdown() async { stop() }
    func resume() {}
    func syncCards() async {}
    func accepted(_ card: Message, expenseId: EntityID?, ledgerId: EntityID?, planId: EntityID?) {}
    func dismissed(_ card: Message) {}
}

@MainActor
final class FakeRunner: AgentRunner {
    let conversation: Conversation
    let reply: String
    var defaultTargetId: EntityID?
    var onChange: (() -> Void)?
    var onConversationChange: (() -> Void)?
    var onToolDraft: ((ToolDraftUpdate) -> Void)?
    var mockReply: ((EntityID) -> Void)?
    private let store: LedgerStore
    private var mockStreaming = false
    private var task: Task<Void, Never>?

    init(conversation: Conversation, reply: String, store: LedgerStore) {
        self.conversation = conversation
        self.reply = reply
        self.store = store
    }

    var isRunning: Bool { mockReply != nil ? mockStreaming : task != nil }
    var status: AgentStatus? { isRunning ? .thinking : nil }

    func finishMockReply() {
        mockStreaming = false
        onChange?()
    }

    func send(_ text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource], answer: ChoiceAnswer?) throws -> EntityID {
        guard task == nil else { throw AgentStoreError.busy(.runnerSend) }
        let turn = try store.appendUserTurn(conversationId: conversation.id, text: text, places: places, sources: sources, answer: answer)
        if let mockReply {
            mockStreaming = true
            onChange?()
            mockReply(turn.assistant.id)
            return turn.user.id
        }
        task = Task { [self, store, reply] in
            try? await Task.sleep(for: .seconds(2))
            try? store.updateAssistantTurn(messageId: turn.assistant.id, text: reply, status: .complete)
            task = nil
            onChange?()
        }
        onChange?()
        return turn.user.id
    }

    func retry(_ assistant: Message) throws {}
    func restart(_ user: Message, text: String?, places: [Candidate]?) throws { throw AgentStoreError.cannotResume(.restartUnsupported) }
    func stop() { task?.cancel() }
}
