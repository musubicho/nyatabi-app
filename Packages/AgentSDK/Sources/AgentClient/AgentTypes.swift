import Foundation

// Structured tool arguments, schemas and details. Ordinary tools can use Codable instead.
public enum AgentValue: Codable, Sendable, Equatable {
    case object([String: AgentValue]), array([AgentValue]), string(String), number(Decimal), bool(Bool), null

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .bool(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode(Decimal.self) { self = .number(v) }
        else if let v = try? value.decode([String: AgentValue].self) { self = .object(v) }
        else { self = .array(try value.decode([AgentValue].self)) }
    }
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .string(let v): try value.encode(v)
        case .number(let v): try value.encode(v)
        case .bool(let v): try value.encode(v)
        case .null: try value.encodeNil()
        }
    }
    public init<T: Encodable>(_ value: T) throws { self = try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(value)) }
    public func decode<T: Decodable>(_ type: T.Type = T.self) throws -> T { try JSONDecoder().decode(type, from: JSONEncoder().encode(self)) }
    public subscript(_ key: String) -> AgentValue? { if case .object(let value) = self { return value[key] }; return nil }
    public var string: String? { if case .string(let value) = self { return value }; return nil }
}

public enum AgentError: Error, LocalizedError, CustomNSError, Sendable {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable {
        case invalidInput = 1, continuation, missingRunID, sessionConfiguration, toolSchemas, harnessConfiguration, snapshot, providerURL
        case staleCallback, conflictingCheckpoint, staleCheckpoint, unknownTool, unknownOperation, unknownHook, missingField, invalidPayload
        case unknownRunStatus, unknownEvent, invalidPortCall, unknownHarnessOperation, unsupportedContent, invalidMessage
        case modelChanged, noStore, noChat, unexpectedBoundary
    }

    case invalidConfiguration(Reason, String), invalidResponse(Reason, String), runtime(any Error), busy, closed

    public static var errorDomain: String { "AgentClient.AgentError" }

    public var errorCode: Int {
        switch self {
        case .invalidConfiguration(let reason, _), .invalidResponse(let reason, _): 1000 + reason.rawValue
        case .runtime: 1
        case .busy: 2
        case .closed: 3
        }
    }

    public var errorUserInfo: [String: Any] {
        guard case .runtime(let underlying) = self else { return [:] }
        return [NSUnderlyingErrorKey: underlying as NSError]
    }

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(_, let text), .invalidResponse(_, let text): text
        case .runtime(let underlying): underlying.localizedDescription
        case .busy: "Agent session already running"
        case .closed: "Agent session closed"
        }
    }
}

// Throw only for a tool/domain rejection the model can act on. Other errors abort the run.
public struct AgentToolError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum AgentThinkingLevel: String, Codable, Sendable { case off, minimal, low, medium, high, xhigh, max }
public struct AgentModel: Codable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case id, name, provider, api, reasoning, input, contextWindow, maxTokens, thinkingLevel, cost
        case baseURL = "baseUrl"
    }
    public enum API: String, Codable, Sendable { case anthropic = "anthropic-messages", openAI = "openai-completions", lobehub = "lobehub-webapi" }
    public enum Input: String, Codable, Sendable { case text, image }
    public var id: String
    public var name: String
    public var provider: String
    public var api: API
    public var baseURL: URL
    public var reasoning: Bool
    public var input: [Input]
    public var contextWindow: Int
    public var maxTokens: Int
    public var thinkingLevel: AgentThinkingLevel?
    // Required by the provider model contract; pricing is not calculated by this facade.
    private var cost = ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0]

    public init(id: String, api: API, baseURL: URL, provider: String? = nil,
                reasoning: Bool = false, contextWindow: Int = 200_000, maxTokens: Int = 0,
                thinkingLevel: AgentThinkingLevel? = nil) {
        self.id = id; name = id; self.api = api; self.baseURL = baseURL
        self.provider = provider ?? (api == .anthropic ? "anthropic" : api == .lobehub ? "lobehub" : "openai")
        self.reasoning = reasoning; input = [.text, .image]
        self.contextWindow = contextWindow; self.maxTokens = maxTokens; self.thinkingLevel = thinkingLevel
    }
}

public struct AgentConfiguration: Sendable {
    public enum ToolExecution: String, Codable, Sendable { case sequential, parallel }
    public var conversationID: String
    public var systemPrompt: String
    public var model: AgentModel
    public var apiKey: String
    public var timeoutMilliseconds: Int?
    public var toolExecution: ToolExecution = .sequential
    public init(conversationID: String = UUID().uuidString, systemPrompt: String, model: AgentModel, apiKey: String) {
        self.conversationID = conversationID; self.systemPrompt = systemPrompt; self.model = model; self.apiKey = apiKey
    }
}

public enum AgentContent: Codable, Sendable, Equatable {
    case text(String), image(data: Data, mimeType: String)
    private enum CodingKeys: String, CodingKey { case type, text, data, mimeType }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text": self = .text(try c.decode(String.self, forKey: .text))
        case "image": self = .image(data: try c.decode(Data.self, forKey: .data), mimeType: try c.decode(String.self, forKey: .mimeType))
        default: throw AgentError.invalidResponse(.unsupportedContent, "Unsupported tool/input content")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text): try c.encode("text", forKey: .type); try c.encode(text, forKey: .text)
        case .image(let data, let mimeType):
            try c.encode("image", forKey: .type); try c.encode(data, forKey: .data); try c.encode(mimeType, forKey: .mimeType)
        }
    }
}

// Retains provider metadata and unknown fields when snapshots are round-tripped.
public struct AgentMessage: Codable, Sendable, Equatable {
    public enum Role: String, Sendable { case user, assistant, toolResult }
    public enum Completion: String, Sendable { case stop, toolUse, length, error, aborted }
    public struct ToolCall: Decodable, Sendable {
        public let id: String
        public let name: String
        public let arguments: AgentValue
    }
    let value: AgentValue
    public var completion: Completion? { value["stopReason"]?.string.flatMap(Completion.init(rawValue:)) }
    public var toolCallID: String? { value["toolCallId"]?.string }
    public var toolCalls: [ToolCall] {
        guard case .array(let blocks) = value["content"] else { return [] }
        return blocks.filter { $0["type"]?.string == "toolCall" }.compactMap { try? $0.decode(ToolCall.self) }
    }
    public var role: Role { value["role"]?.string.flatMap(Role.init(rawValue:)) ?? .user }
    public var text: String {
        if let text = value["content"]?.string { return text }
        guard case .array(let blocks) = value["content"] else { return "" }
        return blocks.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined()
    }
    public init(content: [AgentContent], timestamp: Date = Date()) throws {
        value = .object(["role": .string("user"), "content": try AgentValue(content),
                         "timestamp": .number(Decimal(timestamp.timeIntervalSince1970 * 1000))])
    }
    public init(from decoder: any Decoder) throws {
        value = try AgentValue(from: decoder)
        guard let role = value["role"]?.string, Role(rawValue: role) != nil, value["content"] != nil else {
            throw AgentError.invalidResponse(.invalidMessage, "Invalid agent message")
        }
    }
    public func encode(to encoder: any Encoder) throws { try value.encode(to: encoder) }
}

public struct AgentInput: Codable, Sendable {
    public let id: String
    public let message: AgentMessage
    public init(id: String = UUID().uuidString, content: [AgentContent]) throws {
        self.id = id; message = try AgentMessage(content: content)
    }
}
public struct AgentEntry: Codable, Sendable, Equatable {
    public let id: String
    public let message: AgentMessage
    public init(id: String, message: AgentMessage) { self.id = id; self.message = message }
}
public struct AgentSnapshot: Codable, Sendable {
    public let version: Int
    public let entries: [AgentEntry]
    public init(entries: [AgentEntry] = []) { version = 1; self.entries = entries }
    public init(data: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: data)
        try validate()
    }
    public func data() throws -> Data { try JSONEncoder().encode(self) }
    func validate() throws {
        guard version == 1, entries.allSatisfy({ !$0.id.isEmpty }), Set(entries.map(\.id)).count == entries.count else {
            throw AgentError.invalidConfiguration(.snapshot, "Unsupported or invalid snapshot")
        }
    }
}
public struct AgentRunIdentity: Codable, Sendable, Equatable {
    public let conversationID: String
    public let runID: String
    private enum CodingKeys: String, CodingKey { case conversationID = "conversationId", runID = "runId" }
}
public struct AgentCheckpoint: Sendable {
    public let run: AgentRunIdentity
    public let entry: AgentEntry
}
public struct AgentToolCall: Codable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case conversationID = "conversationId", runID = "runId", messageID = "messageId", toolCallID = "toolCallId"
        case name, arguments
    }
    public let conversationID: String
    public let runID: String
    public let messageID: String
    public let toolCallID: String
    public let name: String
    public let arguments: AgentValue
}
public struct AgentToolResult: Codable, Sendable {
    public var content: [AgentContent]
    public var details: AgentValue
    public var terminate: Bool?
    public init(content: [AgentContent], details: AgentValue = .null, terminate: Bool? = nil) {
        self.content = content; self.details = details; self.terminate = terminate
    }
}
public struct AgentTool: Sendable {
    public let name: String
    public let label: String
    public let description: String
    public let parameters: AgentValue
    let execute: @Sendable (AgentToolCall) async throws -> AgentToolResult
    public init(name: String, label: String, description: String, parameters: AgentValue,
                execute: @escaping @Sendable (AgentToolCall) async throws -> AgentToolResult) {
        self.name = name; self.label = label; self.description = description; self.parameters = parameters; self.execute = execute
    }
    public init<Arguments: Decodable & Sendable>(name: String, label: String, description: String, parameters: AgentValue,
                arguments: Arguments.Type, execute: @escaping @Sendable (Arguments, AgentToolCall) async throws -> AgentToolResult) {
        self.init(name: name, label: label, description: description, parameters: parameters) { call in
            let decoded: Arguments
            do { decoded = try call.arguments.decode(arguments) }
            catch { throw AgentToolError("Invalid arguments for \(name): \(error.localizedDescription)") }
            return try await execute(decoded, call)
        }
    }
}
public struct AgentExecutionBoundary: Codable, Sendable, Equatable {
    public let location: String
    public let runId: String
    public let messageId: String
    public let toolCallId: String
    public let toolName: String
}
public enum AgentRunResult: Sendable, Equatable { case complete, aborted, failed(String), requiresExecutionLocation(AgentExecutionBoundary) }
public struct AgentEvent: Sendable {
    public enum Kind: Sendable {
        case messageStarted(AgentEntry), messageEnded(AgentEntry)
        case segment(messageID: String, index: Int, text: String)
        case toolDraft(name: String, arguments: Data?)
        case toolStarted(AgentToolCall)
        case toolEnded(messageID: String, toolCallID: String, result: AgentToolResult, isError: Bool)
        case settled(AgentRunResult)
    }
    public let run: AgentRunIdentity
    public let kind: Kind
}

public struct AgentContext: Codable, Sendable {
    private enum CodingKeys: String, CodingKey {
        case conversationID = "conversationId", runID = "runId", systemPrompt, messages
    }
    public let conversationID: String
    public let runID: String
    public let systemPrompt: String
    public var messages: [AgentMessage]
}
public struct AgentBeforeToolContext: Sendable {
    public let context: AgentContext
    public let call: AgentToolCall
}
public enum AgentToolDecision: Sendable { case allow, block(reason: String, terminate: Bool = false) }
public struct AgentToolOutcome: Codable, Sendable {
    public var result: AgentToolResult
    public var isError: Bool
    public init(result: AgentToolResult, isError: Bool = false) { self.result = result; self.isError = isError }
}
public struct AgentAfterToolContext: Sendable {
    public let context: AgentContext
    public let call: AgentToolCall
    public var outcome: AgentToolOutcome
}
public struct AgentTurnContext: Codable, Sendable {
    public let context: AgentContext
    public let message: AgentMessage
    public let toolResults: [AgentMessage]
}
public struct AgentTurnUpdate: Codable, Sendable {
    public var systemPrompt: String?
    public var messages: [AgentMessage]?
    // Provider changes remain restricted to the session's configured origin and API.
    public var model: AgentModel?
    public var thinkingLevel: AgentThinkingLevel?
    public init(systemPrompt: String? = nil, messages: [AgentMessage]? = nil, model: AgentModel? = nil,
                thinkingLevel: AgentThinkingLevel? = nil) {
        self.systemPrompt = systemPrompt; self.messages = messages; self.model = model; self.thinkingLevel = thinkingLevel
    }
}

// Compose hooks in registration order. Block/stop short-circuit; transforms feed the next hook.
// Errors fail the run; Swift Task cancellation follows the active agent run.
public struct AgentHooks: Sendable {
    public var transformContext: (@Sendable (AgentContext) async throws -> [AgentMessage])?
    public var beforeToolCall: (@Sendable (AgentBeforeToolContext) async throws -> AgentToolDecision)?
    public var afterToolCall: (@Sendable (AgentAfterToolContext) async throws -> AgentToolOutcome)?
    public var shouldStopAfterTurn: (@Sendable (AgentTurnContext) async throws -> Bool)?
    public var prepareNextTurn: (@Sendable (AgentTurnContext) async throws -> AgentTurnUpdate?)?
    public var onEvent: (@Sendable (AgentEvent) async throws -> Void)?
    public init() {}
}
