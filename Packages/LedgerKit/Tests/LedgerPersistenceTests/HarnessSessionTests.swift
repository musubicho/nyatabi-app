import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Network
import Testing

/// Serves scripted OpenAI-compatible SSE responses on loopback, one per request, and records request bodies.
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

struct HarnessSessionTests {
    @Test func turnAndMemoryRunThroughTheTypeScriptHarness() async throws {
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "京都", currency: "JPY", myName: "小明").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let prepared = try store.beginAgentRun(conversationId: conversation, text: "以后聚餐默认均摊。晚饭 1200 日元我付的")
        let server = try ScriptedModelServer(replies: [
            ScriptedModelServer.toolCall("propose_expense", #"{"merchant":"晚饭","amount":"1200","currency":"JPY","payer":"小明"}"#),
            ScriptedModelServer.say("已生成卡片，确认后入账。"),
            ScriptedModelServer.say(#"{"memories":[{"key":"dining.split","text":"聚餐默认均摊","evidence":"以后聚餐默认均摊","operation":"remember"}]}"#),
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
        try await session.extractMemories(environment: environment)
        #expect(try store.memories(ledgerId: ledger.id).map(\.key) == ["dining.split"])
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
    func append(_ event: HarnessEvent) {
        count += 1
        if case .compaction(let started) = event { compactions.append(started) }
    }
}
