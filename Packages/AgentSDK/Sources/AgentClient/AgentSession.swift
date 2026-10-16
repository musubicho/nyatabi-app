import Foundation

// A Swift agent session. Transport, script loading and provider message encoding stay internal.
public actor AgentSession {
    private let configuration: AgentConfiguration
    private let tools: [AgentTool]
    private let hooks: [AgentHooks]
    private let checkpoint: @Sendable (AgentCheckpoint) async throws -> Void
    private let onEvent: @Sendable (AgentEvent) async throws -> Void
    private let scriptURL: URL?
    private var entries: [AgentEntry]
    private var runtime: PiAgentRuntime?
    private var activeRun: String?
    private var closed = false

    public init(configuration: AgentConfiguration, snapshot: AgentSnapshot = AgentSnapshot(), tools: [AgentTool] = [],
                hooks: [AgentHooks] = [], checkpoint: @escaping @Sendable (AgentCheckpoint) async throws -> Void = { _ in },
                onEvent: @escaping @Sendable (AgentEvent) async throws -> Void = { _ in }) throws {
        try self.init(configuration: configuration, snapshot: snapshot, tools: tools, hooks: hooks,
                      scriptURL: nil, checkpoint: checkpoint, onEvent: onEvent)
    }

    // The standalone integration probe compiles in-module; library users never supply JS paths.
    init(configuration: AgentConfiguration, snapshot: AgentSnapshot = AgentSnapshot(), tools: [AgentTool] = [],
         hooks: [AgentHooks] = [], scriptURL: URL?,
         checkpoint: @escaping @Sendable (AgentCheckpoint) async throws -> Void = { _ in },
         onEvent: @escaping @Sendable (AgentEvent) async throws -> Void = { _ in }) throws {
        try Self.validate(configuration, snapshot, tools)
        self.configuration = configuration; entries = snapshot.entries; self.tools = tools; self.hooks = hooks
        self.checkpoint = checkpoint; self.onEvent = onEvent; self.scriptURL = scriptURL
    }

    public var isRunning: Bool { activeRun != nil }
    public func snapshot() -> AgentSnapshot { AgentSnapshot(entries: entries) }
    public func prompt(_ input: AgentInput, runID: String = UUID().uuidString) async throws -> AgentRunResult {
        guard input.message.role == .user, !input.id.isEmpty else { throw AgentError.invalidConfiguration(.invalidInput, "Invalid user input") }
        return try await run(id: runID, input: input)
    }
    public func prompt(_ text: String, runID: String = UUID().uuidString) async throws -> AgentRunResult {
        try await prompt(AgentInput(content: [.text(text)]), runID: runID)
    }
    // Resume a host-reconciled transcript ending in user input or a completed tool result.
    public func `continue`(runID: String = UUID().uuidString) async throws -> AgentRunResult {
        guard let last = entries.last, last.message.role == .user || last.message.role == .toolResult else {
            throw AgentError.invalidConfiguration(.continuation, "Continuation requires pending user input or reconciled tool results")
        }
        return try await run(id: runID, input: nil)
    }
    public func cancel() { if let activeRun { runtime?.abort(id: activeRun) } }
    public func close() { closed = true; runtime?.close(); runtime = nil }

    private func run(id: String, input: AgentInput?) async throws -> AgentRunResult {
        guard !closed else { throw AgentError.closed }
        guard activeRun == nil else { throw AgentError.busy }
        guard !id.isEmpty else { throw AgentError.invalidConfiguration(.missingRunID, "Missing run ID") }
        try Task.checkCancellation()
        activeRun = id
        defer { activeRun = nil }
        do {
            let active: PiAgentRuntime
            if let runtime { active = runtime } else {
                let enabled = [
                    ("transformContext", hooks.contains { $0.transformContext != nil }),
                    ("beforeToolCall", hooks.contains { $0.beforeToolCall != nil }),
                    ("afterToolCall", hooks.contains { $0.afterToolCall != nil }),
                    ("shouldStopAfterTurn", hooks.contains { $0.shouldStopAfterTurn != nil }),
                    ("prepareNextTurn", hooks.contains { $0.prepareNextTurn != nil }),
                ].filter { $0.1 }.map { $0.0 }
                let wire = ConfigurationWire(conversationId: configuration.conversationID, systemPrompt: configuration.systemPrompt,
                    model: configuration.model, apiKey: configuration.apiKey, history: entries,
                    tools: tools.map { ToolWire(name: $0.name, label: $0.label, description: $0.description, parameters: $0.parameters) },
                    timeoutMs: configuration.timeoutMilliseconds, toolExecution: configuration.toolExecution, hooks: enabled)
                active = try PiAgentRuntime(configurationJSON: BridgeCodec.encode(wire), scriptURL: scriptURL) { [weak self] operation, payload in
                    guard let self else { throw CancellationError() }
                    return try await self.handle(operation, payload)
                }
                runtime = active
            }
            let result = try await active.run(id: id, inputJSON: input.map { try BridgeCodec.encode($0) })
            return try BridgeCodec.decode(ResultWire.self, result).result
        } catch is CancellationError { throw CancellationError() }
        catch let error as AgentError { throw error }
        catch { throw AgentError.runtime(error) }
    }

    private static func validate(_ configuration: AgentConfiguration, _ snapshot: AgentSnapshot, _ tools: [AgentTool]) throws {
        try snapshot.validate()
        let url = configuration.model.baseURL
        guard !configuration.conversationID.isEmpty, !configuration.apiKey.isEmpty, !configuration.model.id.isEmpty,
              let host = url.host, url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host)),
              configuration.timeoutMilliseconds.map({ $0 > 0 }) ?? true else {
            throw AgentError.invalidConfiguration(.sessionConfiguration, "Invalid agent configuration or provider URL")
        }
        guard Set(tools.map(\.name)).count == tools.count, tools.allSatisfy({ !$0.name.isEmpty && $0.parameters["type"]?.string == "object" }) else {
            throw AgentError.invalidConfiguration(.toolSchemas, "Tools require unique names and object schemas")
        }
    }

    private func handle(_ operation: String, _ payload: String) async throws -> String {
        let identity = try BridgeCodec.decode(AgentRunIdentity.self, payload)
        guard identity.conversationID == configuration.conversationID, identity.runID == activeRun else {
            throw AgentError.invalidResponse(.staleCallback, "Stale or mismatched agent callback")
        }
        switch operation {
        case "checkpoint":
            let entry = try BridgeCodec.decode(CheckpointWire.self, payload).entry
            if let previous = entries.first(where: { $0.id == entry.id }), previous != entry {
                throw AgentError.invalidResponse(.conflictingCheckpoint, "Conflicting checkpoint ID")
            }
            try await checkpoint(AgentCheckpoint(run: identity, entry: entry))
            guard identity.runID == activeRun else { throw AgentError.invalidResponse(.staleCheckpoint, "Stale checkpoint") }
            if !entries.contains(where: { $0.id == entry.id }) { entries.append(entry) }
        case "tool":
            do {
                let call = try BridgeCodec.decode(AgentToolCall.self, payload)
                guard let tool = tools.first(where: { $0.name == call.name }) else { throw AgentError.invalidResponse(.unknownTool, "Unknown tool") }
                return try BridgeCodec.encode(await tool.execute(call))
            } catch let error as AgentToolError { throw error }
            catch { return try BridgeCodec.encode(["fatalError": error.localizedDescription]) }
        case "event":
            let wire = try BridgeCodec.decode(EventWire.self, payload)
            let event = AgentEvent(run: identity, kind: try wire.kind(payload))
            for hook in hooks { try Task.checkCancellation(); try await hook.onEvent?(event) }
            try await onEvent(event)
        case "hook": return try await handleHook(payload)
        default: throw AgentError.invalidResponse(.unknownOperation, "Unknown agent operation")
        }
        return "null"
    }

    private func handleHook(_ payload: String) async throws -> String {
        let wire = try BridgeCodec.decode(HookWire.self, payload)
        switch wire.name {
        case "transformContext":
            var context = wire.context
            for hook in hooks { try Task.checkCancellation(); if let transform = hook.transformContext { context.messages = try await transform(context) } }
            return try BridgeCodec.encode(context.messages)
        case "beforeToolCall":
            let call = try required(wire.call)
            for hook in hooks { try Task.checkCancellation();
                if let before = hook.beforeToolCall, case .block(let reason, let terminate) = try await before(.init(context: wire.context, call: call)) {
                    return try BridgeCodec.encode(BlockWire(block: true, reason: reason, terminate: terminate))
                }
            }
            return "null"
        case "afterToolCall":
            var context = AgentAfterToolContext(context: wire.context, call: try required(wire.call),
                                               outcome: try required(wire.outcome))
            for hook in hooks { try Task.checkCancellation(); if let after = hook.afterToolCall { context.outcome = try await after(context) } }
            return try BridgeCodec.encode(context.outcome)
        case "shouldStopAfterTurn":
            let context = AgentTurnContext(context: wire.context, message: try required(wire.message), toolResults: try required(wire.toolResults))
            for hook in hooks { try Task.checkCancellation(); if let stop = hook.shouldStopAfterTurn, try await stop(context) { return "true" } }
            return "false"
        case "prepareNextTurn":
            let context = AgentTurnContext(context: wire.context, message: try required(wire.message), toolResults: try required(wire.toolResults))
            var update = AgentTurnUpdate()
            for hook in hooks { try Task.checkCancellation();
                if let prepare = hook.prepareNextTurn, let next = try await prepare(context) {
                    update.systemPrompt = next.systemPrompt ?? update.systemPrompt
                    update.messages = next.messages ?? update.messages
                    update.model = next.model ?? update.model
                    update.thinkingLevel = next.thinkingLevel ?? update.thinkingLevel
                }
            }
            return try BridgeCodec.encode(update)
        default: throw AgentError.invalidResponse(.unknownHook, "Unknown agent hook")
        }
    }
}

func required<T>(_ value: T?) throws -> T {
    guard let value else { throw AgentError.invalidResponse(.missingField, "Missing agent callback field") }
    return value
}
enum BridgeCodec {
    static func encode<T: Encodable>(_ value: T) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
    static func decode<T: Decodable>(_ type: T.Type, _ value: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: Data(value.utf8)) }
        catch { throw AgentError.invalidResponse(.invalidPayload, "Invalid \(type): \(error.localizedDescription)") }
    }
}
private struct ToolWire: Encodable { let name: String; let label: String; let description: String; let parameters: AgentValue }
private struct ConfigurationWire: Encodable {
    let conversationId: String; let systemPrompt: String; let model: AgentModel; let apiKey: String
    let history: [AgentEntry]; let tools: [ToolWire]; let timeoutMs: Int?
    let toolExecution: AgentConfiguration.ToolExecution; let hooks: [String]
}
private struct CheckpointWire: Decodable { let entry: AgentEntry }
private struct BlockWire: Encodable { let block: Bool; let reason: String; let terminate: Bool }
private struct HookWire: Decodable {
    let name: String; let context: AgentContext; let call: AgentToolCall?; let outcome: AgentToolOutcome?
    let message: AgentMessage?; let toolResults: [AgentMessage]?
}
struct ResultWire: Decodable {
    let status: String; let error: String?; let boundary: AgentExecutionBoundary?
    var result: AgentRunResult {
        get throws {
            switch status {
            case "complete": .complete
            case "aborted": .aborted
            case "failed": .failed(try required(error))
            case "requires_execution_location": .requiresExecutionLocation(try required(boundary))
            default: throw AgentError.invalidResponse(.unknownRunStatus, "Unknown run status")
            }
        }
    }
}
struct EventWire: Decodable {
    let type: String; let entry: AgentEntry?; let messageId: String?; let index: Int?; let text: String?
    let toolCallId: String?; let result: AgentValue?; let isError: Bool?; let name: String?; let arguments: AgentValue?
    func kind(_ payload: String) throws -> AgentEvent.Kind {
        switch type {
        case "message_start": .messageStarted(try required(entry))
        case "message_end": .messageEnded(try required(entry))
        case "segment": .segment(messageID: try required(messageId), index: try required(index), text: try required(text))
        case "tool_draft": .toolDraft(name: try required(name), arguments: try arguments.map { try JSONEncoder().encode($0) })
        case "tool_start": .toolStarted(try BridgeCodec.decode(AgentToolCall.self, payload))
        case "tool_end": .toolEnded(messageID: try required(messageId), toolCallID: try required(toolCallId),
                                   result: try required(result).decode(AgentToolResult.self), isError: try required(isError))
        case "settled": .settled(try required(result).decode(ResultWire.self).result)
        default: throw AgentError.invalidResponse(.unknownEvent, "Unknown agent event")
        }
    }
}
