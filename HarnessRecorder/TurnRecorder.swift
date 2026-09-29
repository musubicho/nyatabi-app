import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
@testable import Musubicho

@MainActor
struct TurnRecorder {
    let store: LedgerStore
    let scope: ChatScope
    var defaultTargetId: EntityID?
    var settings = Recorder.settings()
    var calls: [[String: Any]] = []

    init(store: LedgerStore, scope: ChatScope, defaultTargetId: EntityID? = nil) {
        self.store = store
        self.scope = scope
        self.defaultTargetId = defaultTargetId
    }

    var conversationId: EntityID {
        get throws {
            switch scope {
            case .ledger(let ledger): try store.openConversation(ledgerId: ledger.id).id
            case .home: try store.openConversation(scope: .home).id
            }
        }
    }

    private func configuration() throws -> (prompt: String, key: String, tools: [AgentTool], model: AgentModel) {
        let prompt = AgentContextBuilder.systemPrompt(for: scope)
        let tools = try store.agentTools(for: scope)
        let config = try settings.configuration(conversationId: try conversationId, systemPrompt: prompt)
        return (prompt, try ChatSession.configurationKey(model: config.model, systemPrompt: prompt, tools: tools), tools, config.model)
    }

    private func sealed(_ runId: EntityID, afterTools: Bool) throws -> [String: Any] {
        try store.writer.read { db in
            let boundaryRow = try Row.fetchOne(db, sql: "SELECT * FROM contextRequest WHERE runId = ? ORDER BY id DESC LIMIT 1", arguments: [runId.description])!
            let session = try Row.fetchOne(db, sql: "SELECT * FROM contextSession WHERE id = ?", arguments: [boundaryRow["sessionId"] as EntityID])!
            return [
                "boundary": boundaryRow["boundary"] as String,
                "sessionId": (session["id"] as EntityID).description,
                "session": ["configurationKey": session["configurationKey"] as String, "systemPrompt": session["systemPrompt"] as String,
                            "coveredSequence": session["coveredSequence"] as Int, "summary": session["summary"] as String],
                "entries": ((try Recorder.json(boundaryRow["snapshot"])) as! [String: Any])["entries"]!,
                "contributions": try Recorder.json(boundaryRow["contributions"]),
            ]
        }
    }

    private static func clockNow(_ expected: [String: Any]) -> Double? {
        for item in expected["contributions"] as? [[String: Any]] ?? [] where item["source"] as? String == "harness.clock" {
            let text = ((item["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            guard let start = text.range(of: "Session 开始时间："), let end = text.range(of: "；时区：") else { continue }
            let iso = String(text[start.upperBound..<end.lowerBound])
            return ISO8601DateFormatter().date(from: iso).map { $0.timeIntervalSince1970 * 1000 }
        }
        return nil
    }

    mutating func prepare(_ prepared: PreparedAgentRun, afterTools: Bool = false, compactionSummary: String? = nil,
                          name: String) throws -> ContextRequest {
        let (prompt, key, tools, model) = try configuration()
        let store = self.store, scope = self.scope, defaultTargetId = self.defaultTargetId
        var env = Recorder.env(store)
        let ports = try Recorder.ports(store)
        let load = try store.harnessLoadContext(runId: prepared.run.id.description, afterTools: afterTools)
        var compaction: ContextCompaction?
        var compactionRecord: Any = NSNull()
        if !afterTools {
            let state = try store.harnessCompactionState(runId: prepared.run.id.description)
            let plan = try store.contextCompactionPlan(prepared)
            if let plan, let compactionSummary { compaction = ContextCompaction(plan: plan, summary: compactionSummary) }
            compactionRecord = ["state": state, "summary": orNull(compactionSummary),
                                "plan": plan.map { ["sessionId": orNull($0.sessionId?.description), "requestId": orNull($0.requestId),
                                                    "coveredSequence": $0.coveredSequence, "input": $0.input] as [String: Any] } as Any? ?? NSNull()]
        }
        let request: ContextRequest = if afterTools {
            try store.prepareContext(prepared, configurationKey: key, systemPrompt: prompt, afterTools: true,
                                     middleware: [ContextMiddleware(id: "memory") { try store.memoryContributions($0) }])
        } else {
            try store.prepareContext(prepared, configurationKey: key, systemPrompt: prompt, compaction: compaction,
                                     middleware: ChatSession.contextMiddleware(store: store, scope: scope, defaultTargetId: defaultTargetId, runId: prepared.run.id))
        }
        let expected = try sealed(prepared.run.id, afterTools: afterTools)
        if let now = Self.clockNow(expected) { env["now"] = now }
        calls.append([
            "name": name, "kind": "prepare", "env": env, "ports": ports, "loadContext": load, "compaction": compactionRecord,
            "input": ["runId": prepared.run.id.description, "afterTools": afterTools, "conversationId": try conversationId.description,
                      "scope": scope.ledger == nil ? "home" : "ledger", "ledgerId": orNull(scope.ledger?.id.description),
                      "defaultTargetId": orNull(defaultTargetId?.description),
                      "model": try Recorder.encodable(model), "systemPrompt": prompt, "configurationKey": key,
                      "tools": try tools.map { ["name": $0.name, "label": $0.label, "description": $0.description,
                                                "parameters": try Recorder.encodable($0.parameters)] }],
            "expected": expected,
        ])
        return request
    }

    mutating func tool(_ prepared: PreparedAgentRun, messageId: String, callId: String, name: String, arguments: String,
                       receipts: [(String, String, String)] = [], record: String) throws -> AgentToolExecution {
        let env = Recorder.env(store)
        let ports = try Recorder.ports(store, receipts: receipts, transcripts: false)
        let execution = try store.executeAgentProposal(conversationId: prepared.run.conversationId, runId: prepared.run.id,
                                                       assistantMessageId: messageId, toolCallId: callId, arguments: arguments)
        let conversation = try store.writer.read { try Conversation.fetchOne($0, key: prepared.run.conversationId.description)! }
        calls.append([
            "name": record, "kind": "tool", "env": env, "ports": ports,
            "input": ["conversationId": prepared.run.conversationId.description, "scope": conversation.ledgerId == nil ? "home" : "ledger",
                      "ledgerId": orNull(conversation.ledgerId?.description), "name": name, "arguments": arguments],
            "expected": ["isError": execution.isError, "errorMessage": orNull(execution.errorMessage),
                         "text": ((try Recorder.json(execution.resultJSON) as! [String: Any])["content"] as! [[String: Any]])[0]["text"]!,
                         "hasProposal": execution.proposalId != nil],
        ])
        return execution
    }

    mutating func memory(record: String) throws -> MemoryExtractionJob? {
        guard let job = try store.nextMemoryExtraction() else { return nil }
        calls.append([
            "name": record, "kind": "memoryInput", "ports": try Recorder.ports(store),
            "input": ["runId": job.runId.description, "text": job.text, "ledgerId": orNull(job.ledgerId?.description)],
            "expected": ["prompt": AgentMemoryExtractor.prompt, "input": try AgentMemoryExtractor.input(job, store: store)],
        ])
        return job
    }

    func write(_ name: String) throws {
        try Recorder.write(name, ["calls": calls])
    }
}
