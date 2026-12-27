import Foundation
import os

public struct HarnessEnvironment: Codable, Sendable {
    public var now: Double
    public var locale: String
    public var timeZone: String
    public var actorId: String

    public init(actorId: String, now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) {
        self.now = now.timeIntervalSince1970 * 1000
        self.locale = locale.identifier(.bcp47)
        self.timeZone = timeZone.identifier
        self.actorId = actorId
    }
}

public enum HarnessScope: Sendable {
    case ledger(id: String)
    case home(defaultTargetId: String?)
}

public enum HarnessEvent: Sendable {
    case agent(AgentEvent)
    case ledgerDraft(Data)
    case planDraft(Data)
    case receiptDraft(Data)
    case expenseDraft(Data)
    case compaction(started: Bool)
    case memoryUsed(Data)
    case retrying
}

public struct HarnessRelay: Codable, Sendable {
    public var url: String
    public var token: String
    public var runId: String
    public var conversationId: String
    public var turnId: String
    public var timeZone: String
    public var headers: [String: String]?
    // A group run: when the asker's own points run out, members of this group who share theirs may pay.
    public var poolLedgerId: String?

    public init(url: URL, token: String, runId: String, conversationId: String, turnId: String, timeZone: String, headers: [String: String]? = nil,
                poolLedgerId: String? = nil) {
        self.url = url.absoluteString; self.token = token; self.runId = runId; self.conversationId = conversationId; self.turnId = turnId
        self.timeZone = timeZone
        self.headers = headers
        self.poolLedgerId = poolLedgerId
    }
}

// What a group run wrote: the rows to post to the group (the harness's GroupReplyRow JSON array) and the memory jobs it queued.
public struct HarnessGroupReply: Sendable {
    public let result: AgentRunResult
    public let rows: Data
    public let memoryJobs: Data
}

public struct HarnessUsage: Decodable, Sendable {
    public struct Tokens: Decodable, Sendable {
        public let input: Int, cacheRead: Int, cacheWrite: Int
        public let output: Int?
    }
    public let kind: String
    public let runId: String?
    public let usage: Tokens
    public let request: Tokens
    public let searches: Int
    public let cold: Bool
    public let cost: Double?
    public let ttftMs: Int?
    public let durationMs: Int?
    public let prompt: String?
    public let response: String?

    private enum CodingKeys: String, CodingKey { case kind, runId, usage, request, searches, cold, cost, ttftMs, durationMs, prompt, response }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        runId = try c.decodeIfPresent(String.self, forKey: .runId)
        usage = try c.decode(Tokens.self, forKey: .usage)
        request = try c.decode(Tokens.self, forKey: .request)
        searches = try c.decode(Int.self, forKey: .searches)
        cold = try c.decode(Bool.self, forKey: .cold)
        cost = try c.decodeIfPresent(Double.self, forKey: .cost)
        ttftMs = try c.decodeIfPresent(Double.self, forKey: .ttftMs).map { Int($0.rounded()) }
        durationMs = try c.decodeIfPresent(Double.self, forKey: .durationMs).map { Int($0.rounded()) }
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt)
        response = try c.decodeIfPresent(String.self, forKey: .response)
    }

    var logLine: String {
        let requestTokens = request.input + request.cacheRead + request.cacheWrite
        let hit = requestTokens > 0 ? String(format: "%.1f%%", Double(request.cacheRead) / Double(requestTokens) * 100) : "-"
        let usageTokens = usage.input + usage.cacheRead + usage.cacheWrite
        let search = searches > 0 ? " search=\(searches) +\(usageTokens - requestTokens)" : ""
        let timing = ttftMs.flatMap { ttft in durationMs.map { " ttft=\(ttft)ms dur=\($0)ms" } } ?? ""
        return "usage \(kind) \(runId ?? "-") in=\(request.input) read=\(request.cacheRead) write=\(request.cacheWrite) out=\(usage.output ?? 0) hit=\(hit)\(search)\(cold ? " cold" : "")\(timing)"
    }
}

// Runs the TypeScript harness in JavaScriptCore. Storage and ledger reads stay on the Swift side behind `ports`.
public actor HarnessSession {
    public typealias Ports = @Sendable (_ target: String, _ method: String, _ arguments: Data) async throws -> Data
    private let model: AgentModel
    private let apiKey: String
    private let ports: Ports
    private let onEvent: @Sendable (HarnessEvent) async throws -> Void
    private let relay: HarnessRelay?
    private let memoryEnabled: Bool
    private let onRawEvent: (@Sendable (Data) async throws -> Void)?
    private let authorizeHTTPRequest: (@Sendable () async throws -> Void)?
    private let channel: (any ModelRelayChannel)?
    private let onUsage: (@Sendable (HarnessUsage) async -> Void)?
    // Chats run their tools as repl scripts in a QuickJS sandbox.
    private let codeReplies = CodeReplies()
    private let codeSessions = CodeSessions()
    private var runtime: PiAgentRuntime?
    private var activeRun: String?

    public init(model: AgentModel, apiKey: String, relay: HarnessRelay? = nil, channel: (any ModelRelayChannel)? = nil, memoryEnabled: Bool = false,
                authorizeHTTPRequest: (@Sendable () async throws -> Void)? = nil, ports: @escaping Ports,
                onRawEvent: (@Sendable (Data) async throws -> Void)? = nil,
                onUsage: (@Sendable (HarnessUsage) async -> Void)? = nil,
                onEvent: @escaping @Sendable (HarnessEvent) async throws -> Void = { _ in }) throws {
        let url = model.baseURL
        guard !apiKey.isEmpty, !model.id.isEmpty, let host = url.host, url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)) else {
            throw AgentError.invalidConfiguration(.harnessConfiguration, "Invalid agent configuration or provider URL")
        }
        self.model = model; self.apiKey = apiKey; self.ports = ports; self.onEvent = onEvent
        self.authorizeHTTPRequest = authorizeHTTPRequest
        self.relay = relay; self.channel = relay == nil ? nil : channel; self.memoryEnabled = memoryEnabled; self.onRawEvent = onRawEvent; self.onUsage = onUsage
    }

    public func runTurn(runID: String, conversationID: String, scope: HarnessScope, recover: Bool,
                        environment: HarnessEnvironment, location: Data? = nil, placeRefs: Data? = nil, attachedFiles: Bool = false) async throws -> AgentRunResult {
        let scopeWire: [String: Any] = switch scope {
        case .ledger(let id): ["kind": "ledger", "ledgerId": id, "defaultTargetId": NSNull()]
        case .home(let target): ["kind": "home", "ledgerId": NSNull(), "defaultTargetId": target ?? NSNull()]
        }
        var request: [String: Any] = [
            "runId": runID, "conversationId": conversationID, "scope": scopeWire, "recover": recover,
        ]
        if let location { request["location"] = try JSONSerialization.jsonObject(with: location) }
        // This message's ref base and the places on earlier cards, so a proposal can attach them by ref.
        if let placeRefs { request["placeRefs"] = try JSONSerialization.jsonObject(with: placeRefs) }
        // The chat has a table file the user attached: scripts get the longer file limits.
        if attachedFiles { request["attachedFiles"] = true }
        let result = try await run(id: runID, entry: "turn", request: request, environment: environment)
        return try BridgeCodec.decode(ResultWire.self, result).result
    }

    public func assistLedgerForm(conversationID: String, knowsMe: Bool, form: Data?, text: String, history: AgentSnapshot,
                                 environment: HarnessEnvironment, kind: String = "ledger", trip: [String: String] = [:],
                                 ledgerID: String? = nil, images: [(mimeType: String, data: Data)] = []) async throws -> (AgentRunResult, AgentSnapshot) {
        let result = try await run(id: UUID().uuidString, entry: "ledgerForm", request: [
            "conversationId": conversationID, "knowsMe": knowsMe, "form": try form.map { try JSONSerialization.jsonObject(with: $0) } ?? NSNull(), "text": text,
            "history": try JSONSerialization.jsonObject(with: try JSONEncoder().encode(history.entries)),
            "kind": kind, "trip": trip, "ledgerId": ledgerID ?? NSNull(), "images": images.map { ["mimeType": $0.mimeType, "data": $0.data.base64EncodedString()] },
        ], environment: environment)
        struct FormWire: Decodable { let status: String; let error: String?; let history: [AgentEntry]? }
        let wire = try BridgeCodec.decode(FormWire.self, result)
        return (try BridgeCodec.decode(ResultWire.self, result).result, AgentSnapshot(entries: wire.history ?? history.entries))
    }

    // Runs one group turn in a capsule. `input` is the harness's GroupCapsuleInput JSON plus `runId`, `triggerId` and `ledgerId`.
    public func runGroupTurn(runID: String, input: Data, environment: HarnessEnvironment) async throws -> HarnessGroupReply {
        guard var request = try JSONSerialization.jsonObject(with: input) as? [String: Any] else {
            throw AgentError.invalidConfiguration(.harnessConfiguration, "A group turn needs an object")
        }
        request["runId"] = runID
        let result = try await run(id: runID, entry: "groupTurn", request: request, environment: environment)
        guard let object = try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any] else {
            throw AgentError.invalidResponse(.invalidPayload, "Invalid group turn result")
        }
        return HarnessGroupReply(result: try BridgeCodec.decode(ResultWire.self, result).result,
                                 rows: try JSONSerialization.data(withJSONObject: object["rows"] ?? []),
                                 memoryJobs: try JSONSerialization.data(withJSONObject: object["memoryJobs"] ?? []))
    }

    // Works through the memory jobs the `store` port hands out. Jev goes through the relay at `jevBaseURL` with this session's relay token.
    public func runMemoryJobs(jevBaseURL: URL, environment: HarnessEnvironment) async throws -> AgentRunResult {
        let result = try await run(id: UUID().uuidString, entry: "memoryJobs", request: ["jevBaseUrl": jevBaseURL.absoluteString], environment: environment)
        return try BridgeCodec.decode(ResultWire.self, result).result
    }

    private static let drafts: [String: @Sendable (Data) -> HarnessEvent] = [
        "ledger_draft": HarnessEvent.ledgerDraft, "plan_draft": HarnessEvent.planDraft,
        "receipt_draft": HarnessEvent.receiptDraft, "expense_draft": HarnessEvent.expenseDraft,
    ]

    public func cancel() { if let activeRun { runtime?.abort(id: activeRun) } }
    public func close() {
        codeSessions.closeAll()
        codeReplies.cancelAll()
        runtime?.close()
        runtime = nil
    }

    private func run(id: String, entry: String, request: [String: Any], environment: HarnessEnvironment) async throws -> String {
        guard activeRun == nil else { throw AgentError.busy }
        try Task.checkCancellation()
        activeRun = id
        defer { activeRun = nil }
        let active: PiAgentRuntime
        if let runtime { active = runtime } else {
            let configuration = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(model))
            var config: [String: Any] = ["harness": true, "model": configuration, "apiKey": apiKey, "memoryEnabled": memoryEnabled]
            if let relay { config["relay"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(relay)) }
            let json = try JSONSerialization.data(withJSONObject: config)
            active = try PiAgentRuntime(configurationJSON: String(decoding: json, as: UTF8.self), authorizeHTTPRequest: authorizeHTTPRequest,
                                        channel: channel) { [weak self] operation, payload in
                guard let self else { throw CancellationError() }
                return try await self.handle(operation, payload)
            }
            runtime = active
        }
        var body = request
        body["env"] = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(environment))
        let input = try JSONSerialization.data(withJSONObject: ["entry": entry, "request": body])
        do {
            return try await active.run(id: id, inputJSON: String(decoding: input, as: UTF8.self))
        } catch is CancellationError { throw CancellationError() }
        catch let error as AgentError { throw error }
        catch { throw AgentError.runtime(error) }
    }

    private func handle(_ operation: String, _ payload: String) async throws -> String {
        switch operation {
        case "port":
            guard let object = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
                  let target = object["target"] as? String, let method = object["method"] as? String else {
                throw AgentError.invalidResponse(.invalidPortCall, "Invalid harness port call")
            }
            let arguments = try JSONSerialization.data(withJSONObject: object["args"] ?? [], options: [.fragmentsAllowed])
            return String(decoding: try await ports(target, method, arguments), as: UTF8.self)
        case "event":
            if let onRawEvent { try await onRawEvent(Data(payload.utf8)); return "null" }
            let object = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
            if let type = object?["type"] as? String, let event = Self.drafts[type] {
                try await onEvent(event(try JSONSerialization.data(withJSONObject: object?["draft"] ?? NSNull(), options: [.fragmentsAllowed])))
            } else if object?["type"] as? String == "memory_used" {
                try await onEvent(.memoryUsed(try JSONSerialization.data(withJSONObject: object?["memories"] ?? [])))
            } else if object?["type"] as? String == "retry" {
                try await onEvent(.retrying)
            } else if let type = object?["type"] as? String, type == "compaction_start" || type == "compaction_end" {
                try await onEvent(.compaction(started: type == "compaction_start"))
            } else {
                let identity = try BridgeCodec.decode(AgentRunIdentity.self, payload)
                let wire = try BridgeCodec.decode(EventWire.self, payload)
                try await onEvent(.agent(AgentEvent(run: identity, kind: try wire.kind(payload))))
            }
            return "null"
        case "runCode":
            struct Wire: Decodable {
                struct Request: Decodable { let session: String; let setup: String; let source: String; let limits: CodeSessions.Limits }
                let id: Int
                let request: Request
            }
            let wire = try JSONDecoder().decode(Wire.self, from: Data(payload.utf8))
            guard let runtime else { throw AgentError.invalidResponse(.unknownHarnessOperation, "Running code is off") }
            let replies = codeReplies
            let request = wire.request
            let outcome = await codeSessions.run(session: request.session, setup: request.setup, source: request.source, limits: request.limits) { name, arguments in
                let (call, waiter) = replies.open()
                runtime.codeCall(run: wire.id, call: call, name: name, arguments: arguments)
                return waiter.wait()
            } onCancel: { replies.cancelAll() }
            return String(decoding: try JSONEncoder().encode(outcome), as: UTF8.self)
        case "closeCode":
            struct Close: Decodable { let session: String }
            codeSessions.close(try JSONDecoder().decode(Close.self, from: Data(payload.utf8)).session)
            // A host call the closed script is blocked on gets its answer now instead of after the 120 s wait.
            codeReplies.cancelAll()
            return "null"
        case "codeReply":
            struct Reply: Decodable { let callId: Int; let ok: Bool; let reply: String }
            let reply = try JSONDecoder().decode(Reply.self, from: Data(payload.utf8))
            let text = reply.ok ? reply.reply : String(decoding: try JSONEncoder().encode(["error": reply.reply]), as: UTF8.self)
            codeReplies.resolve(reply.callId, reply: text)
            return "null"
        case "usage":
            let logger = Logger(subsystem: "dev.innei.musubicho", category: "usage")
            guard let record = try? JSONDecoder().decode(HarnessUsage.self, from: Data(payload.utf8)) else {
                logger.error("Undecodable usage record (\(payload.utf8.count, privacy: .public) bytes)")
                return "null"
            }
            logger.info("\(record.logLine, privacy: .public)")
            await onUsage?(record)
            return "null"
        default:
            throw AgentError.invalidResponse(.unknownHarnessOperation, "Unknown harness operation")
        }
    }
}
