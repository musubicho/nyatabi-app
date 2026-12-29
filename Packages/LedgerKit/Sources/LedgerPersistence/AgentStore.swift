import Foundation
import GRDB
import LedgerDomain

public enum AgentRunStatus: String, Codable, Sendable { case running, complete, failed, aborted, interrupted }

public struct AgentRunRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "agentRun"
    public var id: EntityID
    public var conversationId: EntityID
    public var userMessageId: EntityID
    public var status: AgentRunStatus
    public var error: String?
    public var createdAt: Date
    public var updatedAt: Date
}

public struct AgentTranscriptEntry: Codable, FetchableRecord, PersistableRecord, Sendable {
    public static let databaseTableName = "agentTranscript"
    public var conversationId: EntityID
    public var id: String
    public var sequence: Int
    public var runId: EntityID?
    public var sourceMessageId: String?
    public var formatVersion: Int = 1
    public var payload: String
}

public struct PreparedAgentRun: Sendable {
    public let run: AgentRunRecord
    public let historyJSON: String
    // nil means continue from the restored user/toolResult tail, without adding another user input.
    public let inputJSON: String?

    package init(run: AgentRunRecord, historyJSON: String, inputJSON: String?) {
        self.run = run
        self.historyJSON = historyJSON
        self.inputJSON = inputJSON
    }
}

public struct AgentImage: Sendable {
    public var mimeType: String
    public var data: Data
    public var id: EntityID?
    public init(mimeType: String, data: Data, id: EntityID? = nil) {
        self.mimeType = mimeType
        self.data = data
        self.id = id
    }
}

public struct AgentToolExecution: Sendable {
    public let resultJSON: String
    public let proposalId: EntityID?
    public let isError: Bool
    public let errorMessage: String?
}

extension LedgerStore {
    public func beginAgentRun(conversationId: EntityID, text: String, images: [AgentImage] = [], files: [AgentFile] = [], places: [Candidate] = [],
                              sources: [SharedSource] = [], answer: ChoiceAnswer? = nil) throws -> PreparedAgentRun {
        let attachments = try MessageAttachments(places: places, sources: sources, answer: answer)
        let files = try MessageFiles.validate(files)
        guard images.count > 0 || !files.isEmpty || !attachments.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentStoreError.invalidMessage(.emptyMessage)
        }
        let directory = attachmentDirectory
        return try withStoredImages(images) { stored in try writer.write { db in
            try Self.requireIdle(db, conversationId)
            try Self.importAgentHistory(db, conversationId)
            let history = try Self.contextEntries(Self.transcript(db, conversationId))
            guard try Self.pendingCalls(history).isEmpty else { throw AgentStoreError.needsRecovery }
            try Self.settleChoices(db, conversationId, answer: answer)
            let now = Date()
            let numbered = try MessageAttachments(places: places, sources: sources, answer: Self.numberedAnswer(db, conversationId: conversationId, answer))
            let user = Message(id: EntityID(), conversationId: conversationId, role: .user, text: text,
                               status: .complete, createdAt: now, updatedAt: now, payload: try numbered.payload)
            try user.insert(db)
            for image in stored { try Self.insertImage(db, image, messageId: user.id, at: now) }
            for file in files { try MessageFiles.insert(db, file, messageId: user.id, at: now) }
            return try Self.startRun(db, directory, user, images: stored.map { ($0.id, $0.mimeType) }, history: history)
        } }
    }

    // Expenses already recorded from the removed cards stay in the ledger; only the conversation is rewound.
    public func restartTurn(conversationId: EntityID, userMessageId: EntityID, text: String?, places: [Candidate]? = nil) throws -> PreparedAgentRun {
        let directory = attachmentDirectory
        return try writer.write { db in
            try Self.requireIdle(db, conversationId)
            guard var user = try Message.fetchOne(db, key: userMessageId.description), user.conversationId == conversationId, user.role == .user,
                  try EntityID.fetchOne(db, sql: "SELECT id FROM message WHERE conversationId = ? AND role = 'user' ORDER BY createdAt DESC, id DESC LIMIT 1",
                                        arguments: [conversationId.description]) == userMessageId else { throw AgentStoreError.cannotResume(.restartNotLatest) }
            // A photo dropped from the message stays out of the retried turn; one still uploading or failed must not reach the model yet.
            let rows = try Row.fetchAll(db, sql: "SELECT id, mimeType, uploadState FROM messageImage WHERE messageId = ? AND removedAt IS NULL ORDER BY rowid",
                                        arguments: [userMessageId.description])
            guard rows.allSatisfy({ ($0["uploadState"] as String?) == nil }) else { throw AgentStoreError.invalidMessage(.photosNotUploaded) }
            let images = rows.map { (id: $0["id"] as EntityID, mimeType: $0["mimeType"] as String) }
            let stored = try MessageAttachments.decode(user.payload)
            let attachments = try places.map { try MessageAttachments(places: $0, sources: stored.sources, answer: stored.answer) } ?? stored
            user.payload = try attachments.payload
            if let text {
                user.text = text
                user.updatedAt = Date()
            }
            if places != nil { user.updatedAt = Date() }
            let hasFiles = try !MessageFiles.previews(db, messageId: userMessageId).isEmpty
            guard !images.isEmpty || hasFiles || !attachments.isEmpty || !user.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentStoreError.invalidMessage(.emptyRestart)
            }
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            let runs = "SELECT id FROM agentRun WHERE userMessageId = ?"
            let id = userMessageId.description
            try db.execute(sql: """
                DELETE FROM agentTranscript WHERE runId IN (\(runs)) OR id = ?;
                DELETE FROM message WHERE agentRunId IN (\(runs)) AND id <> ?;
                UPDATE message SET agentRunId = NULL WHERE id = ?;
                DELETE FROM agentRun WHERE userMessageId = ?;
                DELETE FROM contextSession WHERE conversationId = ? AND id NOT IN (SELECT sessionId FROM contextRequest);
                """, arguments: [id, id, id, id, id, id, conversationId.description])
            try user.update(db)
            let history = try Self.contextEntries(Self.transcript(db, conversationId))
            guard try Self.pendingCalls(history).isEmpty else { throw AgentStoreError.needsRecovery }
            return try Self.startRun(db, directory, user, images: images, history: history)
        }
    }

    static func startRun(_ db: Database, _ directory: URL, _ user: Message, images: [(id: EntityID, mimeType: String)],
                                 history: [AgentTranscriptEntry]) throws -> PreparedAgentRun {
        let now = Date()
        var content: [[String: Any]] = images.map { ["type": "image", "mimeType": $0.mimeType, "imageId": $0.id.description] }
        if !user.text.isEmpty { content.append(["type": "text", "text": user.text]) }
        let attachments = try MessageAttachments.decode(user.payload)
        let files = try MessageFiles.previews(db, messageId: user.id)
        for text in try attachments.modelTexts + files.map({ "<attachment>\n\($0)\n</attachment>" }) { content.append(["type": "text", "text": text]) }
        let run = AgentRunRecord(id: EntityID(), conversationId: user.conversationId, userMessageId: user.id, status: .running, createdAt: now, updatedAt: now)
        try run.insert(db)
        let plain = images.isEmpty && attachments.isEmpty && files.isEmpty
        let payload = try AgentJSON.encode(["role": "user", "content": plain ? user.text as Any : content, "timestamp": user.createdAt.timeIntervalSince1970 * 1000])
        try insertTranscript(db, user.conversationId, id: user.id.description, runId: run.id, payload: payload)
        try db.execute(sql: "UPDATE message SET agentRunId = ?, agentMessageId = ? WHERE id = ?",
                       arguments: [run.id.description, user.id.description, user.id.description])
        try touchConversation(db, user.conversationId)
        let input = try modelMessage(db, directory, AgentJSON.object(payload), inlineImages: true)
        return PreparedAgentRun(run: run, historyJSON: try historyJSON(db, directory, history, inlineFor: nil),
                                inputJSON: try AgentJSON.encode(["id": user.id.description, "message": input]))
    }

    public func insertMemoryNotice(conversationId: EntityID, runId: EntityID, kind: MessageKind, items: Data) throws {
        let payload = String(decoding: try JSONSerialization.data(withJSONObject: ["items": JSONSerialization.jsonObject(with: items)]), as: UTF8.self)
        try writer.write { db in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId.description), run.conversationId == conversationId,
                  let user = try Message.fetchOne(db, key: run.userMessageId.description) else { return }
            let now = Date()
            let at = kind == .memoryWritten ? user.createdAt.addingTimeInterval(0.001) : now
            try Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .complete, createdAt: at, updatedAt: now,
                        kind: kind, payload: payload, agentRunId: runId).insert(db)
            try Self.touchConversation(db, conversationId)
        }
    }

    public func agentTranscript(conversationId: EntityID) throws -> [AgentTranscriptEntry] {
        try writer.read { try Self.transcript($0, conversationId) }
    }

    // Complete pi messages only. UI partial text is stored separately and never used to execute tools.
    public func checkpointAgentMessage(conversationId: EntityID, runId: EntityID, id: String, payload: String) throws {
        let object = try AgentJSON.message(payload)
        let canonical = try AgentJSON.encode(AgentJSON.imageReferences(object))
        try writer.write { db in
            let run = try Self.activeRun(db, conversationId, runId)
            let entries = try Self.transcript(db, conversationId)
            if let existing = entries.first(where: { $0.id == id }) {
                guard existing.runId == run.id, try AgentJSON.identity(existing.payload) == AgentJSON.identity(canonical) else { throw AgentStoreError.identityConflict }
                return
            }
            guard !id.isEmpty, id.hasPrefix(runId.description + ":") else { throw AgentStoreError.invalidMessage(.checkpointId) }
            guard let role = object["role"] as? String, role != "user" else { throw AgentStoreError.invalidMessage(.checkpointRole) } // user was committed by beginAgentRun
            var sourceId: String?
            if role == "toolResult" {
                guard let callId = object["toolCallId"] as? String, let source = try entries.reversed().first(where: { entry in
                    try AgentJSON.calls(entry.payload).contains(where: { $0.id == callId })
                }), let call = try AgentJSON.calls(source.payload).first(where: { $0.id == callId }),
                      call.name == object["toolName"] as? String else { throw AgentStoreError.invalidMessage(.checkpointToolCall) }
                guard try !entries.contains(where: { entry in
                    try entry.sourceMessageId == source.id && AgentJSON.object(entry.payload)["toolCallId"] as? String == callId
                }) else { throw AgentStoreError.identityConflict }
                sourceId = source.id
                if let stored = try Self.execution(db, conversationId, source.id, callId) {
                    let committed = try AgentJSON.object(stored.resultJSON)
                    guard try AgentJSON.resultBody(committed) == AgentJSON.resultBody(object) else { throw AgentStoreError.identityConflict }
                } else {
                    // pi may reject unknown tools or invalid arguments before calling Swift.
                    guard object["isError"] as? Bool == true else { throw AgentStoreError.invalidMessage(.checkpointUncommittedResult) }
                    try Self.saveExecution(db, conversationId, source.id, call, result: canonical, proposalId: nil)
                }
            }
            let entry = AgentTranscriptEntry(conversationId: conversationId, id: id, sequence: 0, runId: runId,
                                             sourceMessageId: sourceId, payload: canonical)
            _ = try Self.pendingCalls(Self.contextEntries(entries + [entry]))
            try Self.insertTranscript(db, conversationId, id: id, runId: runId, source: sourceId, payload: canonical)
            if role == "assistant" {
                let failed = AgentJSON.incomplete(object)
                try Self.projectText(db, run, id: id, text: AgentJSON.text(object), status: failed ? .failed : .complete,
                                     error: failed ? (object["errorMessage"] as? String ?? "interrupted") : nil)
            }
            try Self.touchConversation(db, conversationId)
        }
    }

    public func updateAgentText(conversationId: EntityID, runId: EntityID, messageId: String, text: String) throws {
        try writer.write { db in
            let run = try Self.activeRun(db, conversationId, runId)
            guard messageId.hasPrefix(runId.description + ":"),
                  try AgentTranscriptEntry.filter(Column("conversationId") == conversationId.description && Column("id") == messageId).fetchCount(db) == 0 else {
                throw AgentStoreError.staleRun(.textCommitted)
            }
            try Self.projectText(db, run, id: messageId, text: text, status: .streaming)
        }
    }

    public func finishAgentRun(conversationId: EntityID, runId: EntityID, status: AgentRunStatus, error: String? = nil) throws {
        guard [.complete, .failed, .aborted].contains(status) else { throw AgentStoreError.invalidMessage(.finishStatus) }
        try writer.write { db in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId.description), run.conversationId == conversationId else { throw AgentStoreError.staleRun(.finishUnknownRun) }
            if run.status == status { return }
            guard run.status == .running else { throw AgentStoreError.staleRun(.finishNotRunning) }
            if status == .complete {
                let entries = try Self.transcript(db, conversationId)
                guard let last = entries.last, !AgentJSON.incomplete(try AgentJSON.object(last.payload)),
                      (try AgentJSON.object(last.payload))["role"] as? String != "user",
                      try Self.pendingCalls(Self.contextEntries(entries)).isEmpty else { throw AgentStoreError.needsRecovery }
            }
            try db.execute(sql: "UPDATE agentRun SET status = ?, error = ?, updatedAt = ? WHERE id = ?",
                           arguments: [status.rawValue, error, Date(), runId.description])
            try db.execute(sql: "UPDATE message SET status = 'failed', error = ?, updatedAt = ? WHERE agentRunId = ? AND status = 'streaming'",
                           arguments: [error ?? (status == .aborted ? "aborted" : "interrupted"), Date(), runId.description])
            try db.execute(sql: "DELETE FROM chatHistoryCursor WHERE runId = ?", arguments: [runId.description])
            try Self.placeNearbyCards(db, runId: runId)
            if status != .complete {
                try Self.ensureFailureMessage(db, run, error: error ?? (status == .aborted ? "aborted" : "failed"))
            }
        }
    }

    // Grounding Lite sources must follow the reply they support, so the card moves under the run's text and keeps the places it cites.
    static func placeNearbyCards(_ db: Database, runId: EntityID) throws {
        let messages = try Message.filter(Column("agentRunId") == runId.description).order(Column("createdAt")).fetchAll(db)
        let replies = messages.filter { $0.kind == .text && $0.role == .assistant }
        let text = replies.map(\.text).joined(separator: "\n")
        let mentioned = text.matches(of: /\[(\d+)\]/).compactMap { Int($0.1) }
        for var card in messages where card.kind == .nearbyResult {
            guard let data = card.payload?.data(using: .utf8), var payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let eligible = payload["eligible"] as? [Int] ?? []
            var cited: [Int] = []
            for ref in mentioned where eligible.contains(ref) && !cited.contains(ref) { cited.append(ref) }
            payload["cited"] = Array(cited.prefix(3))
            card.payload = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
            if let last = replies.last { card.createdAt = max(card.createdAt, last.createdAt.addingTimeInterval(0.001)) }
            card.updatedAt = Date()
            try card.update(db)
        }
    }

    static func interruptRunningAgents(_ db: Database) throws {
        let local = "status = 'running' AND conversationId IN (SELECT id FROM conversation WHERE source = 'local')"
        let runs = try AgentRunRecord.fetchAll(db, sql: "SELECT * FROM agentRun WHERE \(local)")
        try db.execute(sql: "UPDATE agentRun SET status = 'interrupted', error = 'interrupted', updatedAt = ? WHERE \(local)", arguments: [Date()])
        for run in runs {
            try ensureFailureMessage(db, run, error: "interrupted")
            try placeNearbyCards(db, runId: run.id)
        }
    }

    private static func ensureFailureMessage(_ db: Database, _ run: AgentRunRecord, error: String) throws {
        guard try Message.filter(Column("agentRunId") == run.id.description && Column("status") == "failed").fetchCount(db) == 0 else { return }
        try projectText(db, run, id: run.id.description + ":failure", text: "", status: .failed, error: error)
    }

    // Explicit retry only. Pending tool calls are recovered by the harness under the new run; nothing is repeated here.
    // nil means the final assistant message was already committed; only the terminal run status needed repair.
    public func resumeAgentRun(runId: EntityID) throws -> PreparedAgentRun? {
        try writer.write { db in
            guard let previous = try AgentRunRecord.fetchOne(db, key: runId.description),
                  [.failed, .aborted, .interrupted].contains(previous.status) else { throw AgentStoreError.cannotResume(.resumeStatus) }
            try Self.requireIdle(db, previous.conversationId)
            let latest = try AgentRunRecord.fetchOne(db, sql: "SELECT * FROM agentRun WHERE conversationId = ? ORDER BY rowid DESC LIMIT 1", arguments: [previous.conversationId.description])
            guard latest?.id == previous.id else { throw AgentStoreError.cannotResume(.resumeNotLatest) }
            let history = try Self.contextEntries(Self.transcript(db, previous.conversationId))
            let pending = try Self.pendingCalls(history)
            // The run's failure card goes: its own (`:failure`), or an empty reply a provider error stopped (a 401). A reply
            // stopped partway keeps its text on screen.
            try db.execute(sql: "DELETE FROM message WHERE agentRunId = ? AND (agentMessageId = ? OR (role = 'assistant' AND kind = 'text' AND status = 'failed' AND text = ''))",
                           arguments: [previous.id.description, previous.id.description + ":failure"])
            if let last = history.last, pending.isEmpty, (try AgentJSON.object(last.payload))["role"] as? String == "assistant" {
                try db.execute(sql: "UPDATE agentRun SET status = 'complete', error = NULL, updatedAt = ? WHERE id = ?", arguments: [Date(), previous.id.description])
                return nil
            }
            let now = Date()
            let run = AgentRunRecord(id: EntityID(), conversationId: previous.conversationId, userMessageId: previous.userMessageId,
                                     status: .running, createdAt: now, updatedAt: now)
            try run.insert(db)
            return PreparedAgentRun(run: run, historyJSON: try Self.historyJSON(db, attachmentDirectory, history, inlineFor: previous.userMessageId.description), inputJSON: nil)
        }
    }

    static func activeRun(_ db: Database, _ conversationId: EntityID, _ id: EntityID) throws -> AgentRunRecord {
        guard let run = try AgentRunRecord.fetchOne(db, key: id.description), run.conversationId == conversationId, run.status == .running else {
            throw AgentStoreError.staleRun(.inactiveRun)
        }
        return run
    }

    static func requireIdle(_ db: Database, _ conversationId: EntityID) throws {
        guard try Conversation.fetchOne(db, key: conversationId.description) != nil else { throw AgentStoreError.invalidMessage(.conversationMissing) }
        if try AgentRunRecord.filter(Column("conversationId") == conversationId.description && Column("status") == "running").fetchCount(db) > 0 { throw AgentStoreError.busy(.conversationRunning) }
    }

    package static func transcript(_ db: Database, _ conversationId: EntityID) throws -> [AgentTranscriptEntry] {
        let entries = try AgentTranscriptEntry.filter(Column("conversationId") == conversationId.description).order(Column("sequence")).fetchAll(db)
        guard entries.allSatisfy({ $0.formatVersion == 1 }) else { throw AgentStoreError.invalidMessage(.transcriptVersion) }
        return entries
    }

    package static func contextEntries(_ entries: [AgentTranscriptEntry]) throws -> [AgentTranscriptEntry] {
        let incompleteIds = Set(try entries.filter { AgentJSON.incomplete(try AgentJSON.object($0.payload)) }.map(\.id))
        return entries.filter { !incompleteIds.contains($0.id) && !incompleteIds.contains($0.sourceMessageId ?? "") }
    }

    private static func historyJSON(_ db: Database, _ directory: URL, _ entries: [AgentTranscriptEntry], inlineFor inlineId: String?) throws -> String {
        try AgentJSON.encode(entries.map { entry in
            ["id": entry.id, "message": try modelMessage(db, directory, AgentJSON.object(entry.payload), inlineImages: entry.id == inlineId)]
        })
    }

    // Legacy snapshot callers may request a text stand-in. ContextPipeline always
    // materializes images before sealing a request and preserves them thereafter.
    static func modelMessage(_ db: Database, _ directory: URL, _ message: [String: Any], inlineImages: Bool) throws -> [String: Any] {
        guard message["role"] as? String == "user", let blocks = message["content"] as? [[String: Any]] else { return message }
        var result = message
        result["content"] = try blocks.map { block -> [String: Any] in
            guard block["type"] as? String == "image", let id = block["imageId"] as? String else { return block }
            guard inlineImages, let data = try MessageImageFile.modelData(db, directory, id: id) else {
                return ["type": "text", "text": "(A photo the user sent, already handled at the time)"]
            }
            return ["type": "image", "mimeType": block["mimeType"] ?? "image/jpeg", "imageId": id, "data": data.base64EncodedString()]
        }
        return result
    }

    static func insertTranscript(_ db: Database, _ conversationId: EntityID, id: String, runId: EntityID?, source: String? = nil, payload: String) throws {
        let sequence = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(sequence), 0) + 1 FROM agentTranscript WHERE conversationId = ?", arguments: [conversationId.description]) ?? 1
        try AgentTranscriptEntry(conversationId: conversationId, id: id, sequence: sequence, runId: runId, sourceMessageId: source, payload: payload).insert(db)
    }

    package static func pendingCalls(_ entries: [AgentTranscriptEntry]) throws -> [(AgentTranscriptEntry, AgentJSON.Call)] {
        var pending: [(AgentTranscriptEntry, AgentJSON.Call)] = []
        for entry in entries {
            let message = try AgentJSON.object(entry.payload)
            if message["role"] as? String == "toolResult" {
                guard let first = pending.first, entry.sourceMessageId == first.0.id,
                      message["toolCallId"] as? String == first.1.id else { throw AgentStoreError.invalidMessage(.resultOrder) }
                pending.removeFirst()
            } else {
                guard pending.isEmpty else { throw AgentStoreError.invalidMessage(.unansweredCall) }
                pending = try AgentJSON.calls(entry.payload).map { (entry, $0) }
            }
        }
        return pending
    }

    static func execution(_ db: Database, _ conversationId: EntityID, _ source: String, _ callId: String) throws -> AgentToolExecution? {
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM agentToolExecution WHERE conversationId = ? AND assistantMessageId = ? AND toolCallId = ?", arguments: [conversationId.description, source, callId]) else { return nil }
        let result: String = row["result"]
        let object = try AgentJSON.object(result)
        let isError = object["isError"] as? Bool == true
        return AgentToolExecution(resultJSON: result, proposalId: row["proposalId"], isError: isError,
                                  errorMessage: isError ? AgentJSON.text(object) : nil)
    }

    static func saveExecution(_ db: Database, _ conversationId: EntityID, _ source: String, _ call: AgentJSON.Call, result: String, proposalId: EntityID?) throws {
        try db.execute(sql: "INSERT INTO agentToolExecution (conversationId, assistantMessageId, toolCallId, name, arguments, result, proposalId, completedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                       arguments: [conversationId.description, source, call.id, call.name, call.arguments, result, proposalId?.description, Date()])
    }

    public static let cardTools: Set<String> = ["propose_expense", "propose_expense_changes", "propose_repayment", "propose_ledger", "propose_plans", "propose_plan_changes", "propose_booking",
                                                "open_screen", "propose_settings_change", "propose_action", "propose_import", "feedback", "show_card", "run"]
    // Classic pick-card tools, called by the model directly; in code mode the same cards come from repl and say choice.
    public static let askTools: Set<String> = ["ask_place", "ask_date", "ask_people"]
    // repl and poll are code mode's two tools: their result is read text, or the card a script made.
    public static let readTools: Set<String> = ["search_chat_history", "read_chat_history", "get_current_location", "search_nearby_places", "recall_footprint", "query_expenses", "get_expense", "calculate",
                                                "repl", "poll"]

    enum ProposalOutcome {
        // places: JSON object of the places the card attached by ref, already checked. payload: what the message stores instead of the
        // call's arguments (a uiCard's compiled program and tree).
        case accepted(MessageKind, targetLedgerId: EntityID?, places: String? = nil, payload: String? = nil)
        case read(String)
        case nearby(String, String, choice: Bool = false)
        // A card the tool built from device data (not the model's arguments): text for the model, the card payload, its kind.
        case generated(String, String, MessageKind)
        case rejected(String)
    }

    static func commitProposal(_ db: Database, _ conversationId: EntityID, _ source: String, _ call: AgentJSON.Call, _ outcome: ProposalOutcome,
                               proposalId requested: EntityID? = nil, device: EntityID? = nil) throws -> AgentToolExecution {
        if let existing = try execution(db, conversationId, source, call.id) { return existing }
        guard let next = try pendingCalls(contextEntries(transcript(db, conversationId))).first,
              next.0.id == source, next.1.id == call.id else { throw AgentStoreError.invalidMessage(.commitNotPending) }
        let now = Date()
        var proposalId: EntityID?
        var errorText: String?
        let text: String
        switch outcome {
        case .accepted(let kind, let targetLedgerId, let places, let stored):
            let id = try insertProposal(db, conversationId, source, kind: kind, targetLedgerId: targetLedgerId, payload: stored ?? call.arguments, places: places,
                                        id: requested ?? EntityID(), at: now, device: device)
            proposalId = id
            text = try AgentJSON.encode(["proposalId": id.description, "status": Self.cardStatus(kind)])
        case .read(let content):
            guard readTools.contains(call.name) else { throw AgentStoreError.invalidMessage(.readTool) }
            text = content
        case .nearby(let content, let card, let choice):
            // A pick card says choice (classic ask_* or one a repl script made); repl and poll also carry a script's nearby search card.
            let ask = choice || askTools.contains(call.name)
            guard ask || ["search_nearby_places", "repl", "poll"].contains(call.name) else { throw AgentStoreError.invalidMessage(.nearbyTool) }
            let message = Message(id: EntityID(), conversationId: conversationId, role: .assistant, text: "", status: .complete,
                                  createdAt: now, updatedAt: now, kind: ask ? .choice : .nearbyResult, payload: card,
                                  proposalState: ask ? .pending : nil)
            try message.insert(db)
            try db.execute(sql: "UPDATE message SET agentRunId = (SELECT runId FROM agentTranscript WHERE conversationId = ? AND id = ?) WHERE id = ?",
                           arguments: [conversationId.description, source, message.id.description])
            text = content
        case .generated(let content, let card, let kind):
            proposalId = try insertGeneratedCard(db, conversationId, source: source, tool: call.name, card: card, kind: kind, id: requested ?? EntityID(), now: now)
            text = content
        case .rejected(let message):
            errorText = message
            text = message
        }
        let result = try AgentJSON.encode([
            "role": "toolResult", "toolCallId": call.id, "toolName": call.name,
            "content": [["type": "text", "text": text]], "details": [:] as [String: String],
            "isError": errorText != nil, "timestamp": now.timeIntervalSince1970 * 1000,
        ])
        try saveExecution(db, conversationId, source, call, result: result, proposalId: proposalId)
        return AgentToolExecution(resultJSON: result, proposalId: proposalId, isError: errorText != nil, errorMessage: errorText)
    }

    private static func projectText(_ db: Database, _ run: AgentRunRecord, id: String, text: String, status: MessageStatus, error: String? = nil) throws {
        let existing = try Message.filter(Column("conversationId") == run.conversationId.description && Column("agentMessageId") == id).fetchOne(db)
        if text.isEmpty && status == .complete {
            if let existing { try existing.delete(db) }
            return
        }
        let now = Date()
        let message = Message(id: existing?.id ?? EntityID(), conversationId: run.conversationId, role: .assistant, text: text,
                              status: status, error: error, createdAt: existing?.createdAt ?? now, updatedAt: now,
                              agentRunId: run.id, agentMessageId: id)
        try message.save(db)
    }

    private static func touchConversation(_ db: Database, _ id: EntityID) throws {
        try db.execute(sql: "UPDATE conversation SET updatedAt = ? WHERE id = ?", arguments: [Date(), id.description])
    }

    static func importAgentHistory(_ db: Database, _ conversationId: EntityID) throws {
        let version = try Int.fetchOne(db, sql: "SELECT agentHistoryVersion FROM conversation WHERE id = ?", arguments: [conversationId.description])
        guard version == 0 || version == 1 else { throw AgentStoreError.invalidMessage(.historyVersion) }
        if version == 1 { return }
        let messages = try Message.filter(Column("conversationId") == conversationId.description && Column("status") == "complete")
            .order(Column("createdAt"), Column("id")).fetchAll(db)
        for message in messages {
            let text = message.kind != .text
                ? "(Earlier expense card: \(message.payload ?? ""); state: \(message.proposalState?.rawValue ?? "pending"))" : message.text
            var payload: [String: Any] = ["role": message.role.rawValue, "content": text, "timestamp": message.createdAt.timeIntervalSince1970 * 1000]
            if message.role == .assistant {
                payload["content"] = [["type": "text", "text": text]]
                payload["api"] = "openai-completions"; payload["provider"] = "legacy"; payload["model"] = "legacy"
                payload["stopReason"] = "stop"
                payload["usage"] = ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                                    "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]
            }
            try insertTranscript(db, conversationId, id: message.id.description, runId: nil, payload: AgentJSON.encode(payload))
            try db.execute(sql: "UPDATE message SET agentMessageId = ? WHERE id = ?", arguments: [message.id.description, message.id.description])
        }
        try db.execute(sql: "UPDATE conversation SET agentHistoryVersion = 1 WHERE id = ?", arguments: [conversationId.description])
    }
}

package enum AgentJSON {
    package struct Call { package let id: String; package let name: String; package let arguments: String }
    static func encode(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
    }
    static func object(_ json: String) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { throw AgentStoreError.invalidMessage(.jsonObject) }
        return value
    }
    static func text(_ message: [String: Any]) -> String {
        if let text = message["content"] as? String { return text }
        return (message["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n\n")
    }
    static func imageReferences(_ value: Any) throws -> Any {
        if let array = value as? [Any] { return try array.map(imageReferences) }
        guard let object = value as? [String: Any] else { return value }
        if object["type"] as? String == "image" {
            guard let id = object["imageId"] as? String, EntityID(id) != nil else { throw AgentStoreError.invalidMessage(.imageReference) }
            return ["type": "image", "mimeType": object["mimeType"] ?? "", "imageId": id]
        }
        return try object.mapValues(imageReferences)
    }
    static func identity(_ json: String) throws -> String {
        var value = try object(json)
        if let blocks = value["content"] as? [[String: Any]] {
            value["content"] = blocks.map { $0["type"] as? String == "image" ? ["type": "image", "mimeType": $0["mimeType"] ?? ""] : $0 }
        }
        return try encode(value)
    }
    static func incomplete(_ object: [String: Any]) -> Bool {
        object["role"] as? String == "assistant" && ["error", "aborted", "length"].contains(object["stopReason"] as? String ?? "")
    }
    static func message(_ json: String) throws -> [String: Any] {
        let value = try object(json)
        guard let role = value["role"] as? String, ["user", "assistant", "toolResult"].contains(role), value["timestamp"] is NSNumber else { throw AgentStoreError.invalidMessage(.messageRole) }
        if role == "assistant" {
            guard value["content"] is [[String: Any]], value["model"] is String, value["provider"] is String, value["api"] is String,
                  ["stop", "toolUse", "length", "error", "aborted"].contains(value["stopReason"] as? String ?? "") else { throw AgentStoreError.invalidMessage(.assistantFields) }
            _ = try calls(json)
        } else if role == "toolResult" {
            guard value["toolCallId"] is String, value["toolName"] is String, value["content"] is [[String: Any]], value["isError"] is Bool else { throw AgentStoreError.invalidMessage(.toolResultFields) }
        } else if !(value["content"] is String) && !(value["content"] is [[String: Any]]) { throw AgentStoreError.invalidMessage(.userContent) }
        return value
    }
    static func calls(_ json: String) throws -> [Call] {
        let value = try object(json)
        guard value["role"] as? String == "assistant" else { return [] }
        let calls = try (value["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "toolCall" }.map { block in
            guard let id = block["id"] as? String, !id.isEmpty, let name = block["name"] as? String, !name.isEmpty,
                  let arguments = block["arguments"] as? [String: Any] else { throw AgentStoreError.invalidMessage(.toolCallFields) }
            return Call(id: id, name: name, arguments: try encode(arguments))
        }
        guard Set(calls.map(\.id)).count == calls.count else { throw AgentStoreError.invalidMessage(.duplicateToolCall) }
        return calls
    }
    static func resultBody(_ object: [String: Any]) throws -> String {
        try encode(["content": object["content"] ?? [], "details": object["details"] ?? [:], "isError": object["isError"] ?? false])
    }
}
