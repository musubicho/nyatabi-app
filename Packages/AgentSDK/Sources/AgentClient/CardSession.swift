import Foundation

// One show_card card running on this device: the harness's card runtime (Resources/card-runtime.js, built from
// Packages/Harness/src/cards/runtime.ts) in its own QuickJS context, loaded with the card's compiled program. Every render and
// event gets 50 ms and the context 8 MB; the card makes no host calls. Calls run one at a time, in the order they were made.
public actor CardSession {
    public struct Node: Codable, Sendable, Equatable {
        public let id: String
        public let type: String
        public let props: [String: AgentValue]
        public let children: [Node]
        public let handlers: [String]?
    }

    public struct Render: Decodable, Sendable {
        public let tree: [Node]
        // useState / useMemo and uncontrolled input values: saved with the card so it reopens where the user left it.
        public let hooks: AgentValue
    }

    public struct Submit: Decodable, Sendable {
        public let tree: [Node]
        public let hooks: AgentValue
        public let values: [String: AgentValue]
        public let summary: String?
    }

    public enum Event: String, Sendable { case change, press }

    // The chat the card is in: a home chat binds no ledger setting. Every frame after the first is checked against it.
    public enum Scope: String, Sendable { case home, ledger }

    private struct Reply<V: Decodable>: Decodable {
        let ok: Bool
        let value: V?
        let error: String?
    }

    public enum Failure: Error, LocalizedError, CustomNSError, Sendable, Equatable {
        // Codes reach exported diagnostics. Append new cases; never renumber.
        case missingRuntime, timeout, script(String), output

        public static var errorDomain: String { "AgentClient.CardSession" }
        public var errorCode: Int {
            switch self {
            case .missingRuntime: 1
            case .timeout: 2
            case .script: 3
            case .output: 4
            }
        }
        public var errorDescription: String? {
            switch self {
            case .missingRuntime: "The card runtime is missing from the app."
            case .timeout: "The card passed its time limit and was stopped."
            case .script(let message): message
            case .output: "The card returned something unreadable."
            }
        }
    }

    public static let limits = (cpuMs: 50.0, memoryBytes: 8 << 20)
    private static let runtime: String? = Bundle.module.url(forResource: "card-runtime", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    private static let sessions = CodeSessions()

    private let id = "card:" + UUID().uuidString
    private let program: String
    private let cpuMs: Double
    private var loaded = false
    private var tail: Task<Void, Never>?

    public init(program: String, cpuMs: Double = CardSession.limits.cpuMs) {
        self.program = program
        self.cpuMs = cpuMs
    }

    deinit { Self.sessions.close(id) }

    public func render(data: AgentValue? = nil, settings: [String: AgentValue] = [:], hooks: AgentValue? = nil, draft: Bool = false,
                       scope: Scope = .ledger) async throws -> Render {
        var options: [String: AgentValue] = ["settings": .object(settings), "draft": .bool(draft), "scope": .string(scope.rawValue)]
        if let data { options["data"] = data }
        if let hooks { options["hooks"] = hooks }
        return try await call("__card.render", .object(options))
    }

    // The bound settings changed outside the card (the user flipped one, or another card did): the tree reads them again.
    public func settings(_ values: [String: AgentValue]) async throws -> Render { try await call("__card.settings", .object(values)) }

    public func dispatch(node: String, event: Event, value: AgentValue? = nil) async throws -> Render {
        var payload: [String: AgentValue] = ["node": .string(node), "event": .string(event.rawValue)]
        if let value { payload["value"] = value }
        return try await call("__card.dispatch", .object(payload))
    }

    public func submit() async throws -> Submit { try await call("__card.submit", nil) }

    public func close() { Self.sessions.close(id) }

    private func call<T: Decodable & Sendable>(_ function: String, _ argument: AgentValue?) async throws -> T {
        let previous = tail
        let work = Task { () throws -> T in
            await previous?.value
            return try await run(function, argument)
        }
        tail = Task { _ = try? await work.value }
        return try await work.value
    }

    private func run<T: Decodable>(_ function: String, _ argument: AgentValue?) async throws -> T {
        guard let runtime = Self.runtime else { throw Failure.missingRuntime }
        let encoded = try argument.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
        let load = loaded ? "" : "__card.load(\(String(decoding: try JSONEncoder().encode(program), as: UTF8.self)));\n"
        let outcome = await Self.sessions.run(session: id, setup: runtime, source: load + "\(function)(\(encoded))",
                                              limits: .init(cpuMs: cpuMs, hostCalls: 0, memoryBytes: Self.limits.memoryBytes),
                                              host: { _, _ in #"{"error":"A card makes no host calls."}"# }, onCancel: {})
        switch outcome.status {
        case "timeout": throw Failure.timeout
        case "ok": break
        default: throw Failure.script(outcome.output)
        }
        guard let reply = try? JSONDecoder().decode(Reply<T>.self, from: Data(outcome.output.utf8)) else { throw Failure.output }
        guard reply.ok, let value = reply.value else { throw Failure.script(reply.error ?? "The card failed.") }
        loaded = true
        return value
    }
}
