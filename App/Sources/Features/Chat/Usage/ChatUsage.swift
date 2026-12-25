import LedgerDomain
import LedgerPersistence

@MainActor
final class ChatUsage {
    private var replies: [String: UsageReply] = [:]
    private(set) var shown: [EntityID: UsageReply] = [:]
    // Finished replies that carry a usage row. In Developer mode the row is there from the first frame, showing dashes until the
    // numbers load, so the list doesn't jump when they arrive.
    private(set) var anchors: Set<EntityID> = []
    var enabled = DeveloperMode.isEnabled
    private var wasStreaming = false
    private var fetch: Task<Void, Never>?
    var onLoad: (() -> Void)?

    func load(_ session: ChatSession) {
        guard enabled else { return }
        fetch?.cancel()
        guard session.cloud != nil else {
            set((try? session.store.usage(conversationId: session.conversation.id)) ?? [])
            return
        }
        guard let token = AISource.sessionToken else { return }
        let id = session.conversation.id
        fetch = Task { [weak self, weak session] in
            guard let rows = try? await AppServices.relay.conversationUsage(sessionToken: token, conversationId: id.description),
                  !Task.isCancelled, let session, session.conversation.id == id else { return }
            self?.set(Self.withPrompts(rows, from: (try? session.store.usage(conversationId: id)) ?? []))
        }
    }

    // ponytail: pairs server and device requests by order within (run, kind); a request only one side recorded shifts the rest of that run's prompts.
    static func withPrompts(_ rows: [UsageRow], from local: [UsageRow]) -> [UsageRow] {
        var recorded = Dictionary(grouping: local.filter { $0.prompt != nil }) { "\($0.runId ?? "")|\($0.kind)" }
        return rows.map { row in
            var row = row
            let key = "\(row.runId ?? "")|\(row.kind)"
            if row.prompt == nil, let next = recorded[key]?.first {
                row.prompt = next.prompt
                row.response = next.response
                recorded[key]?.removeFirst()
            }
            return row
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
        guard enabled else { return [] }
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
        let nextAnchors = Set(anchors.values.map(\.id))
        let changed = Set(next.keys).union(shown.keys).filter { next[$0] != shown[$0] }.union(nextAnchors.symmetricDifference(self.anchors))
        shown = next
        self.anchors = nextAnchors
        return changed
    }
}
