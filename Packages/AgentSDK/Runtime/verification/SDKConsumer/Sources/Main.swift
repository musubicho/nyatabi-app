import AgentClient
import Foundation

private actor Evidence {
    var calls = 0
    var text = ""
    func tool() { calls += 1 }
    func event(_ event: AgentEvent) {
        if case .segment(_, _, let segment) = event.kind { text += segment }
    }
    func verify() { precondition(calls == 1 && text.contains("東京")) }
}

/// A separate consumer module: no @testable import, JS paths, App bundle or LedgerKit.
@main struct Consumer {
    static func main() async throws {
        let evidence = Evidence()
        var config = AgentConfiguration(systemPrompt: "sdk-primary",
            model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: CommandLine.arguments[1] + "/sdk")!),
            apiKey: "fixture-secret")
        struct Arguments: Decodable, Sendable { let amount: String }
        let tool = AgentTool(name: "propose_expense", label: "Test", description: "Test tool",
            parameters: .object(["type": .string("object"), "properties": .object([
                "amount": .object(["type": .string("string")])]), "required": .array([.string("amount")])]),
            arguments: Arguments.self) { arguments, _ in
                precondition(arguments.amount == "12.50")
                await evidence.tool()
                return AgentToolResult(content: [.text("pending_confirmation 東京")])
            }
        var context = AgentHooks()
        context.transformContext = { $0.messages + [try AgentMessage(content: [.text("sdk-injected")])] }
        var policy = AgentHooks()
        policy.transformContext = {
            precondition($0.messages.last?.text == "sdk-injected")
            return $0.messages
        }
        policy.afterToolCall = { _ in AgentToolOutcome(result: AgentToolResult(content: [.text("overridden")])) }
        policy.prepareNextTurn = { _ in AgentTurnUpdate(systemPrompt: "sdk-next-system") }
        let session = try AgentSession(configuration: config, tools: [tool], hooks: [context, policy],
                                       onEvent: { await evidence.event($0) })
        let result = try await session.prompt("consumer")
        precondition(result == .complete)
        await evidence.verify()
        let saved = await session.snapshot()
        let restored = try AgentSnapshot(data: saved.data())
        precondition(restored.entries == saved.entries)
        precondition(restored.entries.map(\.message.role) == [.user, .assistant, .toolResult, .assistant])
        await session.close()
        config.systemPrompt = "restored"
        let resumed = try AgentSession(configuration: config,
            snapshot: AgentSnapshot(entries: Array(restored.entries.prefix(3))), tools: [tool])
        let resumedResult = try await resumed.continue()
        precondition(resumedResult == .complete)
        await evidence.verify()
        await resumed.close()
        print("PASS: independent Swift package consumer, bundled runtime, composed hooks, typed tool/events, snapshot/continue without tool replay")
    }
}
