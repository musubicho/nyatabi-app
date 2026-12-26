import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Network
import Testing

// Serves scripted OpenAI-compatible SSE responses on loopback, one per request, and records request bodies.
final class ScriptedModelServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "scripted-model")
    private var replies: [String]
    private(set) var bodies: [String] = []
    private(set) var port: UInt16 = 0

    init(replies: [String]) throws {
        self.replies = replies
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
        ready.wait()
        port = listener.port!.rawValue
    }

    deinit { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        var buffer = Data()
        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, _ in
                guard let self else { return }
                if let data { buffer.append(data) }
                if let text = String(data: buffer, encoding: .utf8), let split = text.range(of: "\r\n\r\n") {
                    let head = text[..<split.lowerBound].lowercased()
                    let length = head.split(separator: "\r\n").first { $0.hasPrefix("content-length:") }
                        .map { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) ?? 0 } ?? 0
                    let body = String(text[split.upperBound...])
                    if body.utf8.count >= length {
                        self.bodies.append(body)
                        let reply = self.replies.isEmpty ? "" : self.replies.removeFirst()
                        let response = "HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\ncontent-length: \(reply.utf8.count)\r\nconnection: close\r\n\r\n" + reply
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                        return
                    }
                }
                if !done { receive() }
            }
        }
        receive()
    }

    static func sse(_ deltas: [[String: Any]], finish: String = "stop") -> String {
        let chunks = deltas.map { ["delta": $0, "finish_reason": NSNull()] as [String: Any] } + [["delta": [String: Any](), "finish_reason": finish]]
        return chunks.map { chunk -> String in
            var choice = chunk
            choice["index"] = 0
            let data = try! JSONSerialization.data(withJSONObject: ["id": "r", "choices": [choice]])
            return "data: \(String(decoding: data, as: UTF8.self))\n\n"
        }.joined() + "data: [DONE]\n\n"
    }

    static func toolCall(_ name: String, _ arguments: String) -> String {
        sse([["tool_calls": [["index": 0, "id": "call-1", "type": "function", "function": ["name": name, "arguments": arguments]]]]], finish: "tool_calls")
    }

    static func say(_ text: String) -> String { sse([["content": text]]) }
}

final class RecordingChannel: ModelRelayChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var received: [Data] = []
    private let events: [[String: Any]]

    private let failure: Error?

    init(failing error: Error) {
        failure = error
        events = []
    }

    init(reply text: String) {
        failure = nil
        let message: [String: Any] = ["role": "assistant", "content": [["type": "text", "text": text]], "api": "openai-completions", "provider": "openai",
                                      "model": "fixture", "stopReason": "stop", "timestamp": 1,
                                      "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                                                "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]]
        events = [
            ["type": "start", "partial": message.merging(["content": [Any]()]) { $1 }],
            ["type": "text_start", "contentIndex": 0, "block": ["type": "text", "text": ""]],
            ["type": "text_delta", "contentIndex": 0, "delta": text],
            ["type": "text_end", "contentIndex": 0, "content": text],
            ["type": "done", "reason": "stop", "message": message],
        ]
    }

    var bodies: [Data] { lock.withLock { received } }

    func open(_ body: Data) async throws -> ModelRelayResponse {
        lock.withLock { received.append(body) }
        if let failure { throw failure }
        let chunks = try events.map { Data("data: \(String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self))\n\n".utf8) }
        return ModelRelayResponse(status: 200, chunks: AsyncThrowingStream { continuation in
            chunks.forEach { continuation.yield($0) }
            continuation.finish()
        })
    }
}

extension ScriptedModelServer {
    // A call to a chat function the way the model makes it in home, ledger and trip chats: one repl script.
    static func script(_ name: String, _ arguments: String) -> String {
        let code = "return tools.\(name)(\(arguments));"
        return toolCall("repl", String(decoding: try! JSONSerialization.data(withJSONObject: ["code": code]), as: UTF8.self))
    }
}

func replResult(_ text: String) -> Any? {
    guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("Result: ") }) else { return nil }
    return try? JSONSerialization.jsonObject(with: Data(line.dropFirst("Result: ".count).utf8), options: .fragmentsAllowed)
}

struct HarnessSessionTests {
    @Test func codeModeRunsReplInQuickJSStopsARunawayLoopAndProposesFromAScript() async throws {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "Analysis", currency: "CNY", myName: "Alice")
        _ = try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: "Dinner", occurredAt: Date(), currency: "CNY",
            lines: [LineDraft(name: "Meal", amountMinor: 101, consumers: [ConsumerDraft(me.id)])],
            payments: [PaymentDraft(me.id, amountMinor: 101)]
        ))
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let code = { (source: String) in String(decoding: try JSONSerialization.data(withJSONObject: ["code": source]), as: UTF8.self) }
        let server = try ScriptedModelServer(replies: [
            ScriptedModelServer.toolCall("repl", try code("const read = tools.read_expenses();\nreturn read.expenses.length")),
            ScriptedModelServer.toolCall("repl", try code("const left = Math.round((100 - 1.01) * 100);\nreturn { carried: typeof read, daily: (Math.round(left / 3) / 100).toFixed(2) }")),
            ScriptedModelServer.say("33.00 CNY a day."),
            ScriptedModelServer.toolCall("repl", try code("while (true) {}")), ScriptedModelServer.say("That took too long."),
            ScriptedModelServer.toolCall("repl", try code("return tools.propose_expense({ merchant: 'Taxi', amount: '12', currency: 'CNY', payer: 'Alice' })")),
            ScriptedModelServer.say("Confirm the taxi card."),
        ])
        let events = EventLog()
        let session = try HarnessSession(model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:\(server.port)/v1")!), apiKey: "test-key", codeMode: true,
                                         ports: { target, method, arguments in
            try store.harnessCall(target: target, method: method, arguments: arguments)
        }, onEvent: { event in await events.append(event) })
        var runs: [EntityID] = []
        for text in ["What is a third of what is left?", "Loop forever.", "Taxi 12"] {
            let prepared = try store.beginAgentRun(conversationId: conversation, text: text)
            runs.append(prepared.run.id)
            let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                                   scope: .ledger(id: ledger.id.description), recover: false,
                                                   environment: HarnessEnvironment(actorId: store.actorId.description))
            #expect(result == .complete, "\(result)")
            try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
        }
        #expect(server.bodies.first?.contains(#""name":"repl""#) == true && server.bodies.first?.contains(#""name":"poll""#) == true)
        #expect(server.bodies.first?.contains(#""name":"query_expenses""#) == false && server.bodies.first?.contains(#""name":"propose_expense""#) == false)
        let tools = try store.agentTranscript(conversationId: conversation)
            .map { try JSONSerialization.jsonObject(with: Data($0.payload.utf8)) as! [String: Any] }
            .filter { $0["role"] as? String == "toolResult" }
        #expect(tools.map { $0["toolName"] as? String } == ["repl", "repl", "repl", "repl"])
        #expect(tools.map { $0["isError"] as? Bool } == [false, false, true, false])
        let text = { (tool: [String: Any]) in ((tool["content"] as? [[String: Any]])?.first?["text"] as? String) ?? "" }
        let value = { (tool: [String: Any]) in replResult(text(tool)) }
        #expect(value(tools[0]) as? Int == 1)
        #expect((value(tools[1]) as? [String: Any])?["daily"] as? String == "33.00" && (value(tools[1]) as? [String: Any])?["carried"] as? String == "undefined")
        #expect(text(tools[2]).contains("time limit"))
        #expect((value(tools[3]) as? [String: Any])?["status"] as? String == "pending_confirmation")
        let cards = try await store.writer.read { try Message.filter(Column("kind") == "proposal").fetchAll($0) }
        #expect(cards.count == 1 && cards.first?.agentRunId == runs[2] && cards.first?.proposalState == .pending)
        #expect(await events.toolsStarted.prefix(3) == ["repl", "read_expenses", "repl"])
        await session.close()
    }

    @Test func aCallToAToolTheChatNoLongerOffersIsAToolErrorAndTheReplyGoesOn() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "京都", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let prepared = try store.beginAgentRun(conversationId: conversation, text: "一共花了多少？")
        let server = try ScriptedModelServer(replies: [
            ScriptedModelServer.toolCall("read_expenses", "{}"),
            ScriptedModelServer.toolCall("made_up_tool", "{}"),
            ScriptedModelServer.script("read_expenses", "{}"),
            ScriptedModelServer.say("还没有记账。"),
        ])
        let session = try HarnessSession(model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:\(server.port)/v1")!), apiKey: "test-key", codeMode: true,
                                         ports: { target, method, arguments in try store.harnessCall(target: target, method: method, arguments: arguments) }, onEvent: { _ in })
        let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                               scope: .ledger(id: ledger.id.description), recover: false,
                                               environment: HarnessEnvironment(actorId: store.actorId.description))
        #expect(result == .complete, "\(result)")
        let tools = try store.agentTranscript(conversationId: conversation).map { try AgentJSON.object($0.payload) }.filter { $0["role"] as? String == "toolResult" }
        #expect(tools.map { $0["toolName"] as? String } == ["read_expenses", "made_up_tool", "repl"])
        #expect(tools.map { $0["isError"] as? Bool } == [true, true, false])
        #expect(tools.prefix(2).map { AgentJSON.text($0) } == ["Tool read_expenses not found", "Tool made_up_tool not found"])
        await session.close()
    }

    @Test func analysisReadsRealLedgerFactsAndStoresResultsWithoutCards() async throws {
        let store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "Analysis", currency: "CNY", myName: "Alice")
        let expense = try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: "Dinner", occurredAt: Date(), currency: "CNY",
            lines: [LineDraft(name: "Meal", amountMinor: 101, consumers: [ConsumerDraft(me.id)])],
            payments: [PaymentDraft(me.id, amountMinor: 101)]
        ))
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let prepared = try store.beginAgentRun(conversationId: conversation, text: "Check my expenses and budget.")
        let server = try ScriptedModelServer(replies: [
            ScriptedModelServer.toolCall("query_expenses", #"{"view":"summary"}"#),
            ScriptedModelServer.toolCall("get_expense", "{\"expense_id\":\"\(expense.id)\"}"),
            ScriptedModelServer.toolCall("calculate", #"{"expression":"(100-1.01)/3","decimal_places":2}"#),
            ScriptedModelServer.say("Your daily budget is 33.00 CNY."),
        ])
        let session = try HarnessSession(model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:\(server.port)/v1")!), apiKey: "test-key", ports: { target, method, arguments in
            try store.harnessCall(target: target, method: method, arguments: arguments)
        }, onEvent: { _ in })
        let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                               scope: .ledger(id: ledger.id.description), recover: false,
                                               environment: HarnessEnvironment(actorId: store.actorId.description))
        #expect(result == .complete, "\(result)")
        let entries = try store.agentTranscript(conversationId: conversation).map { try JSONSerialization.jsonObject(with: Data($0.payload.utf8)) as! [String: Any] }
        let tools = entries.filter { $0["role"] as? String == "toolResult" }
        #expect(tools.count == 3)
        for tool in tools { #expect(tool["isError"] as? Bool == false) }
        let texts = try tools.map { tool in
            let content = tool["content"] as! [[String: Any]]
            return try JSONSerialization.jsonObject(with: Data((content[0]["text"] as! String).utf8)) as! [String: Any]
        }
        #expect(texts[0]["matched_count"] as? Int == 1)
        #expect((texts[0]["totals_by_currency"] as? [[String: String]])?.first?["amount"] == "1.01")
        #expect((texts[1]["expense"] as? [String: Any])?["id"] as? String == expense.id.description)
        #expect(texts[2]["value"] as? String == "33.00")
        #expect(try await store.writer.read { try Message.filter(sql: "kind != 'text'").fetchCount($0) } == 0)
        #expect(server.bodies.count == 4)
        await session.close()
    }

    @Test func aRelayedTurnGoesThroughTheModelChannelInsteadOfHTTP() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "京都", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let prepared = try store.beginAgentRun(conversationId: conversation, text: "你好")
        let channel = RecordingChannel(reply: "你好呀")
        let relay = HarnessRelay(url: URL(string: "http://127.0.0.1:9/api/agent/model")!, token: "t", runId: prepared.run.id.description,
                                 conversationId: conversation.description, turnId: prepared.run.userMessageId.description, timeZone: "UTC")
        let session = try HarnessSession(model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:9/v1")!), apiKey: "cloud",
                                         relay: relay, channel: channel, ports: { target, method, arguments in
            try store.harnessCall(target: target, method: method, arguments: arguments)
        }, onEvent: { _ in })
        let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                               scope: .ledger(id: ledger.id.description), recover: false,
                                               environment: HarnessEnvironment(actorId: store.actorId.description))
        #expect(result == .complete, "\(result)")
        #expect(channel.bodies.count == 1)
        let sent = try #require(channel.bodies.first.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        #expect(sent["conversationId"] as? String == conversation.description)
        #expect(try store.agentTranscript(conversationId: conversation).last?.payload.contains("你好呀") == true)
        await session.close()
    }

    @Test func aRelayThatNeverAnswersReadsAsServerNoResponseLikeHTTP() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "京都", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let prepared = try store.beginAgentRun(conversationId: conversation, text: "你好")
        let relay = HarnessRelay(url: URL(string: "http://127.0.0.1:9/api/agent/model")!, token: "t", runId: prepared.run.id.description,
                                 conversationId: conversation.description, turnId: prepared.run.userMessageId.description, timeZone: "UTC")
        let session = try HarnessSession(model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:9/v1")!), apiKey: "cloud",
                                         relay: relay, channel: RecordingChannel(failing: URLError(.timedOut)), ports: { target, method, arguments in
            try store.harnessCall(target: target, method: method, arguments: arguments)
        }, onEvent: { _ in })
        let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                               scope: .ledger(id: ledger.id.description), recover: false,
                                               environment: HarnessEnvironment(actorId: store.actorId.description))
        guard case .failed(let message) = result else { Issue.record("\(result)"); return }
        #expect(message.contains("serverNoResponse"), "\(message)")
        await session.close()
    }

    @Test func aTurnRunsThroughTheTypeScriptHarness() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "京都", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let prepared = try store.beginAgentRun(conversationId: conversation, text: "以后聚餐默认均摊。晚饭 1200 日元我付的")
        let server = try ScriptedModelServer(replies: [
            ScriptedModelServer.toolCall("propose_expense", #"{"merchant":"晚饭","amount":"1200","currency":"JPY","payer":"小明"}"#),
            ScriptedModelServer.say("已生成卡片，确认后入账。"),
        ])
        let model = AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:\(server.port)/v1")!)
        let events = EventLog()
        let session = try HarnessSession(model: model, apiKey: "test-key", ports: { target, method, arguments in
            try store.harnessCall(target: target, method: method, arguments: arguments)
        }, onEvent: { event in await events.append(event) })
        let environment = HarnessEnvironment(actorId: store.actorId.description)

        let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                               scope: .ledger(id: ledger.id.description), recover: false, environment: environment)
        #expect(result == .complete, "\(result)")
        let roles = try store.agentTranscript(conversationId: conversation).map { (try JSONSerialization.jsonObject(with: Data($0.payload.utf8)) as! [String: Any])["role"] as! String }
        #expect(roles == ["user", "assistant", "toolResult", "assistant"])
        let boundaries = try await store.writer.read { try String.fetchAll($0, sql: "SELECT boundary FROM contextRequest ORDER BY id") }
        #expect(boundaries.count == 2 && boundaries[0] == "input" && boundaries[1].hasPrefix("tools:"))
        let cards = try await store.writer.read { try Message.filter(sql: "kind = 'proposal'").fetchCount($0) }
        #expect(cards == 1)
        #expect(server.bodies.first?.contains(#"<ledger name=\"京都\""#) == true)
        let eventCount = await events.count
        #expect(eventCount > 0)

        try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
        await session.close()
    }

    @Test func aCompactingTurnReportsCompactionAndLeavesAMarker() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "京都", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let server = try ScriptedModelServer(replies: Array(repeating: ScriptedModelServer.say("好"), count: 4)
            + [ScriptedModelServer.say("<summary>之前聊了四轮。</summary>"), ScriptedModelServer.say("好。")])
        let model = AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:\(server.port)/v1")!, contextWindow: 1_000_000)
        let events = EventLog()
        let session = try HarnessSession(model: model, apiKey: "test-key", ports: { target, method, arguments in
            try store.harnessCall(target: target, method: method, arguments: arguments)
        }, onEvent: { event in await events.append(event) })
        let environment = HarnessEnvironment(actorId: store.actorId.description)
        func turn(_ text: String) async throws -> PreparedAgentRun {
            let prepared = try store.beginAgentRun(conversationId: conversation, text: text)
            let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                                   scope: .ledger(id: ledger.id.description), recover: false, environment: environment)
            #expect(result == .complete, "\(result)")
            try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
            return prepared
        }
        for index in 0..<4 { _ = try await turn("第 \(index) 轮") }
        try await store.writer.write { db in
            let row = try Row.fetchOne(db, sql: "SELECT id, payload FROM agentTranscript WHERE conversationId = ? ORDER BY sequence DESC LIMIT 1",
                                       arguments: [conversation.description])!
            var message = try JSONSerialization.jsonObject(with: Data((row["payload"] as String).utf8)) as! [String: Any]
            message["usage"] = ["input": 1, "output": 1, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 2,
                                "request": ["input": 2000, "cacheRead": 170_000, "cacheWrite": 0],
                                "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]
            let payload = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
            try db.execute(sql: "UPDATE agentTranscript SET payload = ? WHERE id = ?", arguments: [payload, row["id"] as String])
        }
        let compacting = try await turn("继续")
        #expect(await events.compactions == [true, false])
        let kinds = try await store.writer.read { db in
            try Message.filter(Column("conversationId") == conversation.description).order(Column("createdAt")).fetchAll(db).suffix(3).map(\.kind)
        }
        #expect(kinds == [.compaction, .text, .text])
        let marker = try await store.writer.read { try Message.filter(sql: "kind = 'compaction'").fetchOne($0) }
        #expect(marker?.agentRunId == compacting.run.id)
        await session.close()
    }
}

actor EventLog {
    private(set) var count = 0
    private(set) var compactions: [Bool] = []
    private(set) var toolsStarted: [String] = []
    func append(_ event: HarnessEvent) {
        count += 1
        if case .compaction(let started) = event { compactions.append(started) }
        if case .agent(let agent) = event, case .toolStarted(let call) = agent.kind { toolsStarted.append(call.name) }
    }
}

@Test func historyToolsRunThroughJavaScriptCoreAndTheNativeReader() async throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openConversation(scope: .home).id
    let original = Message(id: EntityID(), conversationId: conversation, role: .user, text: "Momiji deposit: 3200 JPY, Alice paid.", status: .complete,
                           createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 1))
    try await store.writer.write { try original.insert($0) }
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "Find the original deposit correction")
    let server = try ScriptedModelServer(replies: [
        ScriptedModelServer.toolCall("search_chat_history", #"{"queries":["Momiji deposit"]}"#),
        ScriptedModelServer.toolCall("read_chat_history", #"{"anchor_message_id":"\#(original.id.description)","before":0,"after":0}"#),
        ScriptedModelServer.say("Alice paid 3200 JPY."),
    ])
    let model = AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: "http://127.0.0.1:\(server.port)/v1")!)
    let session = try HarnessSession(model: model, apiKey: "test-key", ports: { target, method, arguments in
        try store.harnessCall(target: target, method: method, arguments: arguments)
    }, onEvent: { _ in })
    let result = try await session.runTurn(runID: prepared.run.id.description, conversationID: conversation.description,
                                           scope: .home(defaultTargetId: nil), recover: false, environment: HarnessEnvironment(actorId: store.actorId.description))
    #expect(result == .complete)
    let messages = try store.agentTranscript(conversationId: conversation).map { try AgentJSON.object($0.payload) }
    let results = messages.filter { $0["role"] as? String == "toolResult" }
    #expect(results.count == 2)
    #expect(results.allSatisfy { $0["isError"] as? Bool == false })
    #expect(try AgentJSON.text(#require(results.last)).contains(original.id.description))
    #expect(try AgentJSON.text(#require(results.last)).contains(original.text))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    await session.close()
}
