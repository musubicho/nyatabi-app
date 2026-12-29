import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    // What a card tool tells the model: a proposal waits for the user; an open card waits for a tap on Open, a feedback card on Send.
    // A direct operation has already run: done, with the value the app returned for the script.
    static func cardStatus(_ kind: MessageKind) -> String {
        switch kind {
        case .openScreen, .feedback: "awaiting_tap"
        case .operationDone: "done"
        default: "pending_confirmation"
        }
    }

    // A pending card (an open card has no state), linked to the run of the assistant message that made it.
    // A uiCard and an operationDone record the device that made them: only that device runs or undoes them.
    static func insertProposal(_ db: Database, _ conversationId: EntityID, _ source: String, kind: MessageKind, targetLedgerId: EntityID?,
                               payload: String, places: String? = nil, id: EntityID, at now: Date, device: EntityID? = nil) throws -> EntityID {
        var payload = payload
        if kind == .uiCard {
            guard var object = try? AgentJSON.object(payload), object["program"] is String else { throw AgentStoreError.invalidMessage(.outcomeKind) }
            object["device"] = device?.description ?? NSNull()
            payload = try AgentJSON.encode(object)
        }
        // A direct operation ran on this device; only this device can undo it (device-local settings, its own record of the call).
        if kind == .operationDone, var object = try? AgentJSON.object(payload) {
            object["device"] = device?.description ?? NSNull()
            payload = try AgentJSON.encode(object)
        }
        if kind == .ledgerProposal {
            try db.execute(sql: "UPDATE message SET proposalState = 'dismissed', updatedAt = ? WHERE conversationId = ? AND kind = 'ledgerProposal' AND proposalState = 'pending'",
                           arguments: [now, conversationId.description])
        }
        let proposal = Message(id: id, conversationId: conversationId, role: .assistant, text: "", status: .complete,
                               createdAt: now, updatedAt: now, kind: kind, payload: payload, proposalState: kind == .openScreen ? nil : .pending,
                               targetLedgerId: targetLedgerId,
                               resolvedPlaces: places)
        try proposal.insert(db)
        try db.execute(sql: "UPDATE message SET agentRunId = (SELECT runId FROM agentTranscript WHERE conversationId = ? AND id = ?) WHERE id = ?",
                       arguments: [conversationId.description, source, id.description])
        return id
    }

    // A proposal a repl script made. It is keyed by its inner id (<repl call id>:<n>), so committing the same call again,
    // as recovery does when it reruns the script, returns the first card instead of adding another.
    func commitInnerCall(conversationId: EntityID, runId: EntityID, assistantMessageId: String, toolCallId: String, innerId: String,
                         name: String, arguments: String, outcome: ProposalOutcome, recoveredRunId: EntityID? = nil) throws -> AgentToolExecution {
        let canonical = try AgentJSON.encode(AgentJSON.object(arguments))
        return try writer.write { db -> AgentToolExecution in
            _ = try Self.activeRun(db, conversationId, recoveredRunId ?? runId)
            let entries = try Self.transcript(db, conversationId)
            // While recovering, the repl call belongs to the interrupted run of the same message.
            guard let source = entries.first(where: { $0.id == assistantMessageId }), recoveredRunId != nil || source.runId == runId,
                  try AgentJSON.calls(source.payload).contains(where: { $0.id == toolCallId && $0.name == "repl" }),
                  innerId.hasPrefix(toolCallId + ":"), Self.cardTools.contains(name) else { throw AgentStoreError.identityConflict }
            if let existing = try Self.execution(db, conversationId, source.id, innerId) { return existing }
            guard case .accepted(let kind, let targetLedgerId, let places, let stored) = outcome else { throw AgentStoreError.invalidMessage(.outcomeKind) }
            let now = Date()
            let id = try Self.insertProposal(db, conversationId, source.id, kind: kind, targetLedgerId: targetLedgerId, payload: stored ?? canonical, places: places,
                                        id: EntityID(), at: now, device: actorId)
            var value: [String: Any] = ["proposalId": id.description, "status": Self.cardStatus(kind)]
            if kind == .operationDone, let ran = try? AgentJSON.object(stored ?? ""), let returned = ran["result"] { value["result"] = returned }
            let result = try AgentJSON.encode([
                "role": "toolResult", "toolCallId": innerId, "toolName": name,
                "content": [["type": "text", "text": try AgentJSON.encode(value)]],
                "details": [:] as [String: String], "isError": false, "timestamp": now.timeIntervalSince1970 * 1000,
            ])
            try Self.saveExecution(db, conversationId, source.id, AgentJSON.Call(id: innerId, name: name, arguments: canonical), result: result, proposalId: id)
            return AgentToolExecution(resultJSON: result, proposalId: id, isError: false, errorMessage: nil)
        }
    }

    public func harnessCommitInnerCall(_ commit: [String: Any]) throws -> [String: Any] {
        guard let conversationId = (commit["conversationId"] as? String).flatMap(EntityID.init), let runId = (commit["runId"] as? String).flatMap(EntityID.init),
              let assistantMessageId = commit["assistantMessageId"] as? String, let toolCallId = commit["toolCallId"] as? String,
              let innerId = commit["innerId"] as? String, let name = commit["name"] as? String, let arguments = commit["arguments"] as? String,
              let outcome = commit["outcome"] as? [String: Any] else { throw AgentStoreError.invalidMessage(.commitFields) }
        let execution = try commitInnerCall(conversationId: conversationId, runId: runId, assistantMessageId: assistantMessageId, toolCallId: toolCallId,
                                            innerId: innerId, name: name, arguments: arguments, outcome: try Self.toolOutcome(outcome),
                                            recoveredRunId: (commit["recoveredRunId"] as? String).flatMap(EntityID.init))
        return ["resultJSON": execution.resultJSON, "isError": execution.isError, "errorMessage": orNull(execution.errorMessage)]
    }
}