import LedgerDomain
import LedgerPersistence

@MainActor
final class ChatUsage {
    private var replies: [String: UsageReply] = [:]
    private(set) var shown: [EntityID: UsageReply] = [:]
    private var wasStreaming = false
    private var fetch: Task<Void, Never>?
    var onLoad: (() -> Void)?

    func load(_ session: ChatSession) {
        guard DeveloperMode.isEnabled else { return }
        fetch?.cancel()
        guard session.cloud != nil else {
            set((try? session.store.usage(conversationId: session.conversation.id)) ?? [])
            return
        }
        guard let token = AISource.sessionToken else { return }
        let id = session.conversation.id
        fetch = Task { [weak self, weak session] in
            guard let rows = try? await AppServices.relay.conversationUsage(sessionToken: token, conversationId: id.description),
                  !Task.isCancelled, session?.conversation.id == id else { return }
            self?.set(rows)
        }
    }

    func streamingChanged(_ session: ChatSession) {
        defer { wasStreaming = session.isStreaming }
        if wasStreaming, !session.isStreaming { load(session) }
    }

    private func set(_ rows: [UsageRow]) {
        replies = Dictionary(UsageReply.group(rows).compactMap { reply in reply.runId.map { ($0, reply) } }, uniquingKeysWith: { $1 })
        onLoad?()
    }

    func refresh(_ messages: [EntityID: Message], streaming: Bool) -> Set<EntityID> {
        guard !replies.isEmpty || !shown.isEmpty else { return [] }
        let activeRun = streaming ? messages.values.filter { $0.role == .user }.max { $0.createdAt < $1.createdAt }?.agentRunId : nil
        var anchors: [EntityID: Message] = [:]
        for message in messages.values where message.role == .assistant && message.kind == .text && message.status == .complete {
            guard let run = message.agentRunId, run != activeRun else { continue }
            if let current = anchors[run], current.createdAt >= message.createdAt { continue }
            anchors[run] = message
        }
        var next: [EntityID: UsageReply] = [:]
        for (run, message) in anchors {
            if let reply = replies[run.description] { next[message.id] = reply }
        }
        let changed = Set(next.keys).union(shown.keys).filter { next[$0] != shown[$0] }
        shown = next
        return changed
    }
}
