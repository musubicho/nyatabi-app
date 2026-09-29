import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

@MainActor
private struct Harness {
    let store: LedgerStore
    let relay = FakeRelay()
    let server = FakeAgentServer()
    let socket: AgentSocket
    let client: RelayClient
    let token: String

    init() async throws {
        store = try LedgerStore.inMemory()
        client = makeClient(relay)
        token = try await client.signIn(appleIdToken: "alice", nonce: "n")
        socket = server.socket()
    }

    func chat() throws -> CloudChat {
        try CloudChat(store: store, relay: client, socket: socket, scope: .home, defaults: UserDefaults(suiteName: EntityID().description)!,
                      sessionToken: { [token] in token },
                      context: { CloudTurnContext(locale: "zh-CN", timeZone: "Asia/Tokyo", actorId: EntityID(), displayName: "小明", defaultTargetId: nil) })
    }

    func messages(_ chat: CloudChat) throws -> [Message] {
        try store.writer.read { try Message.filter(Column("conversationId") == chat.conversation.id.description).order(Column("createdAt")).fetchAll($0) }
    }
}

private func row(_ id: String, role: String = "assistant", text: String = "", kind: String = "text", runId: String? = nil, agentMessageId: String? = nil, at: Double) -> [String: Any] {
    var message: [String: Any] = ["id": id, "role": role, "text": text, "status": "complete", "kind": kind, "createdAt": at, "updatedAt": at]
    if kind != "text" { message["payload"] = "{}"; message["proposalState"] = "pending" }
    message["agentRunId"] = runId
    message["agentMessageId"] = agentMessageId
    return message
}

@MainActor @Test func aTurnStreamsTextMirrorsTheCardAndReportsTheAcceptance() async throws {
    let harness = try await Harness()
    let runId = EntityID().description
    let cardId = EntityID().description
    let replyId = EntityID().description
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "turn.start", let messageId = frame["messageId"] as? String else { return }
        #expect((frame["env"] as? [String: String])?["timeZone"] == "Asia/Tokyo")
        connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId, "userMessageId": messageId])
        connection.push(event(runId, 1, ["type": "text", "messageId": "\(runId):a", "delta": "已生成"]))
        connection.push(event(runId, 2, ["type": "text", "messageId": "\(runId):a", "delta": "卡片"]))
        harness.relay.withState {
            $0.agentMessages = [row(messageId, role: "user", text: "晚饭 1200", runId: runId, agentMessageId: messageId, at: 1_790_000_001_000),
                                row(replyId, text: "已生成卡片", runId: runId, agentMessageId: "\(runId):a", at: 1_790_000_002_000),
                                row(cardId, kind: "proposal", runId: runId, at: 1_790_000_003_000)]
        }
        connection.push(event(runId, 3, ["type": "message_end"]))
        connection.push(settled(runId, 4))
    }
    let chat = try harness.chat()
    var streamed: [String] = []
    chat.onStreamingUpdate = { _, text in streamed.append(text) }
    let sent = try chat.send("晚饭 1200")
    #expect(try harness.messages(chat).map(\.id) == [sent])
    try await waitUntil { !chat.isRunning }
    #expect(streamed.contains("已生成卡片"))
    let rows = try harness.messages(chat)
    #expect(rows.map(\.text) == ["晚饭 1200", "已生成卡片", ""])
    #expect(rows[1].status == .complete && rows[2].kind == .proposal && rows[2].proposalState == .pending)
    let expenseId = EntityID()
    chat.accepted(rows[2], expenseId: expenseId, ledgerId: nil)
    try await waitUntil { harness.relay.withState { $0.cardActions } == ["accept \(cardId) \(expenseId.description)"] }
}

@MainActor @Test func anExhaustedBudgetLeavesAFailureAndTheQuota() async throws {
    let harness = try await Harness()
    harness.server.script = { frame, connection in
        connection.push(["type": "error", "requestId": frame["requestId"]!, "code": "quotaExceeded", "message": "used", "plan": "free", "resetsAt": 1_792_000_000_000])
    }
    let chat = try harness.chat()
    try chat.send("午饭")
    try await waitUntil { !chat.isRunning }
    #expect(chat.quota == CloudQuota(isPro: false, resetsAt: Date(timeIntervalSince1970: 1_792_000_000)))
    let rows = try harness.messages(chat)
    #expect(rows.map(\.status) == [.complete, .failed])
    #expect(rows[1].error == "本月免费 AI 额度已用完")
}

@MainActor @Test func reopeningAChatReplaysTheRunningTurnFromTheStart() async throws {
    let harness = try await Harness()
    let runId = EntityID().description
    let userId = EntityID().description
    let first = try harness.chat()
    harness.relay.withState {
        $0.agentMessages = [row(userId, role: "user", text: "你好", runId: runId, agentMessageId: userId, at: 1_790_000_001_000)]
        $0.agentActiveRunId = runId
    }
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "run.subscribe" else { return }
        #expect(frame["after"] as? Int == 0)
        connection.push(event(runId, 1, ["type": "text", "messageId": "\(runId):a", "delta": "你"]))
        connection.push(event(runId, 2, ["type": "text", "messageId": "\(runId):a", "delta": "也好"]))
        harness.relay.withState {
            $0.agentActiveRunId = nil
            $0.agentMessages.append(row(EntityID().description, text: "你也好", runId: runId, agentMessageId: "\(runId):a", at: 1_790_000_002_000))
        }
        connection.push(settled(runId, 3))
    }
    var streamed: [String] = []
    first.onStreamingUpdate = { _, text in streamed.append(text) }
    await first.resume()
    #expect(streamed.last == "你也好")
    #expect(try harness.messages(first).map(\.text) == ["你好", "你也好"])
    #expect(!first.isRunning)
}
