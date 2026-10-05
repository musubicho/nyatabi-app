import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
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

    func chat(token: @escaping () -> String? = { nil }) throws -> CloudChat {
        try CloudChat(store: store, relay: client, socket: socket, scope: .home, defaults: UserDefaults(suiteName: EntityID().description)!,
                      sessionToken: { [fallback = self.token] in token() ?? fallback },
                      context: { CloudTurnContext(locale: "zh-CN", timeZone: "Asia/Tokyo", actorId: EntityID(), displayName: "小明") })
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

@MainActor @Test func waitingForSyncRecoversWithoutReopeningTheChat() async throws {
    let harness = try await Harness()
    let chat = try harness.chat()
    let runId = EntityID().description
    var recoveries = 0
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "turn.start" else { return }
        connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId])
        for _ in 0..<2 { connection.push(["type": "run.state", "runId": runId, "state": executionState(runId: runId)]) }
    }
    chat.prepareResume = { id in
        #expect(id.description == runId)
        recoveries += 1
        try await Task.sleep(for: .milliseconds(20))
        harness.server.connections.first?.push(settled(runId, 1))
    }
    try chat.send("Plan a new trip")
    try await waitUntil { !chat.isRunning }
    #expect(recoveries == 1)
}

@MainActor @Test(arguments: [false, true]) func failedWaitingRecoveryRetriesAfterSocketReconnection(localDataFailure: Bool) async throws {
    let harness = try await Harness()
    let chat = try harness.chat()
    let runId = EntityID().description
    var recoveries = 0
    harness.server.script = { frame, connection in
        if frame["type"] as? String == "turn.start" {
            connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId])
        }
        if ["turn.start", "run.subscribe"].contains(frame["type"] as? String ?? "") {
            connection.push(["type": "run.state", "runId": runId, "state": executionState(runId: runId)])
        }
    }
    chat.prepareResume = { _ in
        recoveries += 1
        if recoveries == 1 {
            if localDataFailure { throw SyncError.invalidAction("test-action") }
            throw RelayError.offline
        }
        harness.server.connections.last?.push(settled(runId, 1))
    }
    try chat.send("Plan a new trip")
    try await waitUntil { chat.synchronizationFailed }
    #expect(chat.isRunning)
    #expect(chat.synchronizationError == AgentFailure.text(localDataFailure ? "localDataUnavailable" : "offline"))
    harness.server.connections.first?.drop()
    try await waitUntil { !chat.isRunning }
    #expect(recoveries == 2)
    #expect(!chat.synchronizationFailed)
}

@MainActor @Test func stoppingAWaitingRunCancelsRecoveryAndDoesNotResumeItOnReconnect() async throws {
    let harness = try await Harness()
    let chat = try harness.chat()
    let runId = EntityID().description
    var recoveries = 0
    var cancelled = false
    harness.server.script = { frame, connection in
        if frame["type"] as? String == "turn.start" {
            connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId])
            connection.push(["type": "run.state", "runId": runId, "state": executionState(runId: runId)])
        } else if frame["operation"] as? String == "cancel", harness.server.connections.count > 1 {
            connection.push(["type": "run.reply", "requestId": frame["requestId"]!, "runId": runId, "value": [:]])
            connection.push(settled(runId, 1))
        }
    }
    chat.prepareResume = { _ in
        recoveries += 1
        do { try await Task.sleep(for: .seconds(20)) }
        catch { cancelled = true; throw error }
    }
    try chat.send("Plan a new trip")
    try await waitUntil { recoveries == 1 }
    chat.stop()
    try await waitUntil { cancelled }
    harness.server.connections.first?.drop()
    try await waitUntil { !chat.isRunning }
    #expect(recoveries == 1)
    #expect(!chat.synchronizationFailed)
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
        connection.push(event(runId, 1, ["type": "segment", "messageId": "\(runId):a", "index": 0, "text": "已生成"]))
        connection.push(event(runId, 2, ["type": "segment", "messageId": "\(runId):a", "index": 1, "text": "卡片"]))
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
    chat.onChange = { streamed += (try? harness.messages(chat).filter { $0.status == .streaming }.map(\.text)) ?? [] }
    let sent = try chat.send("晚饭 1200")
    #expect(try harness.messages(chat).map(\.id) == [sent])
    try await waitUntil { !chat.isRunning }
    #expect(streamed.contains("已生成\n<next/>\n卡片"))
    let rows = try harness.messages(chat)
    #expect(rows.map(\.text) == ["晚饭 1200", "已生成卡片", ""])
    #expect(rows[1].status == .complete && rows[2].kind == .proposal && rows[2].proposalState == .pending)
    let expenseId = EntityID()
    chat.accepted(rows[2], expenseId: expenseId, ledgerId: nil)
    try await waitUntil { harness.relay.withState { $0.cardActions } == ["accept \(cardId) \(expenseId.description)"] }
}

@MainActor @Test func aToolDraftStaysUntilTheCardIsMirrored() async throws {
    let harness = try await Harness()
    let runId = EntityID().description
    let cardId = EntityID().description
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "turn.start", let messageId = frame["messageId"] as? String else { return }
        connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId, "userMessageId": messageId])
        let draft: [String: Any] = ["type": "tool_draft", "messageId": "\(runId):a", "index": 0, "name": "propose_expense"]
        connection.push(event(runId, 1, draft.merging(["arguments": NSNull()]) { $1 }))
        connection.push(event(runId, 2, draft.merging(["arguments": ["merchant": "Lawson"]]) { $1 }))
        harness.relay.withState { $0.agentMessages = [row(cardId, kind: "proposal", runId: runId, at: 1_790_000_003_000)] }
        connection.push(event(runId, 3, ["type": "tool_end", "messageId": "\(runId):a", "toolCallId": "call-1"]))
    }
    let chat = try harness.chat()
    var drafts: [CloudToolDraft] = []
    var cardWhenCleared: Bool?
    chat.onChange = {
        if let draft = chat.draft, drafts.last != draft { drafts.append(draft) }
        if chat.draft == nil, !drafts.isEmpty, cardWhenCleared == nil {
            cardWhenCleared = (try? harness.messages(chat).contains { $0.id.description == cardId }) ?? false
        }
    }
    try chat.send("Lawson")
    try await waitUntil { cardWhenCleared != nil }
    #expect(drafts == [CloudToolDraft(name: "propose_expense", payload: nil), CloudToolDraft(name: "propose_expense", payload: #"{"merchant":"Lawson"}"#)])
    #expect(cardWhenCleared == true)
    harness.server.connections.first?.push(settled(runId, 4))
    try await waitUntil { !chat.isRunning }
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
    #expect(rows[1].error == "quotaExceeded")
    chat.clearQuota()
    #expect(chat.quota == nil)
}

@MainActor @Test func replayDoesNotRestreamAMessageTheServerAlreadyFinished() async throws {
    let harness = try await Harness()
    let runId = EntityID().description
    let userId = EntityID().description
    let chat = try harness.chat()
    harness.relay.withState {
        $0.agentMessages = [row(userId, role: "user", text: "你好", runId: runId, agentMessageId: userId, at: 1_790_000_001_000),
                            row(EntityID().description, text: "你好呀", runId: runId, agentMessageId: "\(runId):a", at: 1_790_000_002_000)]
        $0.agentActiveRunId = runId
    }
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "run.subscribe" else { return }
        connection.push(event(runId, 1, ["type": "segment", "messageId": "\(runId):a", "index": 0, "text": "你好呀"]))
        connection.push(event(runId, 2, ["type": "message_end", "entry": ["id": "\(runId):a"]]))
        connection.push(event(runId, 3, ["type": "segment", "messageId": "\(runId):b", "index": 0, "text": "再见"]))
        harness.relay.withState { $0.agentActiveRunId = nil }
        connection.push(settled(runId, 4))
    }
    var streamed: [String] = []
    chat.onChange = { streamed += (try? harness.messages(chat).filter { $0.status == .streaming }.map(\.text)) ?? [] }
    await chat.resume()
    #expect(!streamed.contains("你好呀"))
    #expect(streamed.contains("再见"))
}

@MainActor @Test func aRunSettledByARestartIsFollowedToTheRecoveredRun() async throws {
    let harness = try await Harness()
    let old = EntityID().description
    let recovered = EntityID().description
    let userId = EntityID().description
    let chat = try harness.chat()
    harness.relay.withState {
        $0.agentMessages = [row(userId, role: "user", text: "你好", runId: old, agentMessageId: userId, at: 1_790_000_001_000)]
        $0.agentActiveRunId = old
    }
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "run.subscribe", let runId = frame["runId"] as? String else { return }
        if runId == old {
            harness.relay.withState { $0.agentActiveRunId = recovered }
            return connection.push(["type": "run.settled", "runId": old, "seq": 0, "result": ["status": "failed", "error": "interrupted"]])
        }
        connection.push(event(recovered, 1, ["type": "segment", "messageId": "\(recovered):a", "index": 0, "text": "接上了"]))
        harness.relay.withState {
            $0.agentActiveRunId = nil
            $0.agentMessages.append(row(EntityID().description, text: "接上了", runId: recovered, agentMessageId: "\(recovered):a", at: 1_790_000_002_000))
        }
        connection.push(settled(recovered, 2))
    }
    await chat.resume()
    #expect(try harness.messages(chat).map(\.text) == ["你好", "接上了"])
    #expect(!chat.isRunning)
}

@MainActor @Test func stoppingATurnTheServerNeverAnsweredEndsIt() async throws {
    let harness = try await Harness()
    let chat = try harness.chat()
    try chat.send("晚饭")
    try await waitUntil { harness.server.connections.first?.sent.contains { $0["type"] as? String == "turn.start" } == true }
    chat.stop()
    try await waitUntil { !chat.isRunning }
    #expect(try harness.messages(chat).last?.error == "aborted")
}

@MainActor @Test func aCardAcceptRejectedForAnExpiredSessionStaysQueued() async throws {
    let harness = try await Harness()
    var token: String? = "expired"
    let chat = try harness.chat(token: { token })
    let card = Message(id: EntityID(), conversationId: chat.conversation.id, role: .assistant, text: "", status: .complete, createdAt: Date(), updatedAt: Date())
    chat.accepted(card, expenseId: EntityID(), ledgerId: nil)
    try await Task.sleep(for: .milliseconds(200))
    #expect(harness.relay.withState { $0.cardActions }.isEmpty)
    token = nil
    await chat.resume()
    try await waitUntil { harness.relay.withState { $0.cardActions }.count == 1 }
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
        connection.push(event(runId, 1, ["type": "segment", "messageId": "\(runId):a", "index": 0, "text": "你"]))
        connection.push(event(runId, 2, ["type": "segment", "messageId": "\(runId):a", "index": 1, "text": "也好"]))
        harness.relay.withState {
            $0.agentActiveRunId = nil
            $0.agentMessages.append(row(EntityID().description, text: "你也好", runId: runId, agentMessageId: "\(runId):a", at: 1_790_000_002_000))
        }
        connection.push(settled(runId, 3))
    }
    var streamed: [String] = []
    first.onChange = { streamed += (try? harness.messages(first).filter { $0.status == .streaming }.map(\.text)) ?? [] }
    await first.resume()
    #expect(streamed.last == "你\n<next/>\n也好")
    #expect(try harness.messages(first).map(\.text) == ["你好", "你也好"])
    #expect(!first.isRunning)
}

@MainActor @Test func aPhotoTurnSendsItsLocalImageIdAndPhotosFromAnotherDeviceMirrorWithoutBytes() async throws {
    let harness = try await Harness()
    let runId = EntityID().description
    let otherMessage = EntityID().description
    let otherImage = EntityID().description
    var sentImages: [[String: Any]] = []
    harness.server.script = { frame, connection in
        guard frame["type"] as? String == "turn.start", let messageId = frame["messageId"] as? String else { return }
        sentImages = frame["images"] as? [[String: Any]] ?? []
        connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId, "userMessageId": messageId])
        harness.relay.withState {
            var mine = row(messageId, role: "user", text: "看", runId: runId, agentMessageId: messageId, at: 1_790_000_001_000)
            mine["images"] = [["id": sentImages.first?["id"] ?? "", "mimeType": "image/jpeg", "byteCount": 3, "sha256": "x"]]
            var other = row(otherMessage, role: "user", text: "另一台", agentMessageId: otherMessage, at: 1_790_000_000_500)
            other["images"] = [["id": otherImage, "mimeType": "image/png", "byteCount": 9, "sha256": "abc"]]
            $0.agentMessages = [other, mine]
        }
        connection.push(settled(runId, 1))
    }
    let chat = try harness.chat()
    let sent = try chat.send("看", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2, 3]))])
    try await waitUntil { !chat.isRunning }
    let localIds = try await harness.store.writer.read { try String.fetchAll($0, sql: "SELECT CAST(id AS TEXT) FROM messageImage WHERE messageId = ?", arguments: [sent.description]) }
    #expect(sentImages.map { $0["id"] as? String } == localIds.map(Optional.some))
    let mirrored = try await harness.store.writer.read {
        try String.fetchOne($0, sql: "SELECT mimeType || ' ' || byteCount || ' ' || sha256 FROM messageImage WHERE id = ? AND messageId = ?", arguments: [otherImage, otherMessage])
    }
    #expect(mirrored == "image/png 9 abc")
    #expect(!FileManager.default.fileExists(atPath: harness.store.attachmentDirectory.appendingPathComponent(otherImage).path))
}
