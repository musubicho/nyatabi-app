import Foundation

private actor SDKObservations {
    var saved: [AgentEntry] = []
    var toolCount = 0
    var text = ""
    var hookStarted = false
    var hookCancelled = false
    func checkpoint(_ checkpoint: AgentCheckpoint) async throws {
        try await Task.sleep(for: .milliseconds(5))
        saved.append(checkpoint.entry)
    }
    func execute(_ call: AgentToolCall) {
        precondition(saved.last?.id == call.messageID, "tool ran before awaited checkpoint")
        toolCount += 1
    }
    func event(_ event: AgentEvent) {
        if case .segment(_, _, let segment) = event.kind { text += segment }
    }
    func waitInHook() async throws {
        hookStarted = true
        do { try await Task.sleep(for: .seconds(30)) }
        catch { hookCancelled = true; throw error }
        preconditionFailure("hook cancellation did not arrive")
    }
    func assertSuccess() {
        precondition(toolCount == 1 && text.contains("東京"))
        precondition(saved.map(\.message.role) == [.user, .assistant, .toolResult, .assistant])
    }
}

struct SDKProbe {
    static func run(script: URL? = nil, base: String) async throws {
        let configuration = AgentConfiguration(conversationID: "sdk", systemPrompt: "sdk-primary",
            model: AgentModel(id: "fixture", api: .openAI, baseURL: URL(string: base + "/sdk")!), apiKey: "fixture-secret")
        let schema = try JSONDecoder().decode(AgentValue.self, from: Data(#"{"type":"object","properties":{"amount":{"type":"string"}},"required":["amount"]}"#.utf8))
        let evidence = SDKObservations()
        struct Arguments: Decodable, Sendable { let amount: String }
        let tool = AgentTool(name: "propose_expense", label: "Proposal", description: "Test", parameters: schema, arguments: Arguments.self) { arguments, call in
            precondition(arguments.amount == "12.50")
            await evidence.execute(call)
            return AgentToolResult(content: [.text("pending_confirmation 東京")], details: .object(["proposalId": .string("p1")]))
        }
        var first = AgentHooks()
        first.transformContext = { context in context.messages + [try AgentMessage(content: [.text("sdk-injected")])] }
        first.afterToolCall = { context in
            var outcome = context.outcome
            outcome.result.content = [.text("first override")]
            return outcome
        }
        var second = AgentHooks()
        second.transformContext = { context in
            precondition(context.messages.last?.text == "sdk-injected", "transforms were not composed")
            return context.messages
        }
        second.beforeToolCall = { context in
            precondition(context.call.name == "propose_expense")
            return .allow
        }
        second.afterToolCall = { context in
            precondition(context.outcome.result.content == [.text("first override")])
            return AgentToolOutcome(result: AgentToolResult(content: [.text("pending_confirmation 東京 overridden")], details: .null))
        }
        second.prepareNextTurn = { _ in AgentTurnUpdate(systemPrompt: "sdk-next-system") }
        second.shouldStopAfterTurn = { _ in false }
        let session = try AgentSession(configuration: configuration, tools: [tool], hooks: [first, second], scriptURL: script,
                                       checkpoint: { try await evidence.checkpoint($0) }, onEvent: { await evidence.event($0) })
        let result = try await session.prompt("start", runID: "sdk-run")
        precondition(result == .complete)
        await evidence.assertSuccess()
        let snapshot = await session.snapshot()
        let restoredSnapshot = try AgentSnapshot(data: snapshot.data())
        precondition(snapshot.entries == restoredSnapshot.entries, "snapshot lost provider fields")
        precondition(!snapshot.entries.contains { $0.message.text == "sdk-injected" })
        await session.close()
        var restoredConfiguration = configuration
        restoredConfiguration.systemPrompt = "restored"
        let restored = try AgentSession(configuration: restoredConfiguration,
            snapshot: AgentSnapshot(entries: Array(restoredSnapshot.entries.prefix(3))), tools: [tool], scriptURL: script)
        let resumed = try await restored.continue(runID: "sdk-resumed")
        precondition(resumed == .complete)
        await evidence.assertSuccess() // No tool replay.
        await restored.close()

        var plainConfiguration = configuration
        plainConfiguration.systemPrompt = "plain"
        var block = AgentHooks()
        block.beforeToolCall = { _ in .block(reason: "denied") }
        block.shouldStopAfterTurn = { _ in true }
        let blocked = try AgentSession(configuration: plainConfiguration, tools: [tool], hooks: [block], scriptURL: script)
        let blockedResult = try await blocked.prompt("blocked")
        precondition(blockedResult == .complete)
        await blocked.close()
        await evidence.assertSuccess()

        let rejectedTool = AgentTool(name: "propose_expense", label: "Proposal", description: "Test", parameters: schema) { _ in
            throw AgentToolError("Unknown payer")
        }
        let recoverable = try AgentSession(configuration: plainConfiguration, tools: [rejectedTool], scriptURL: script)
        let recoveredResult = try await recoverable.prompt("domain rejection")
        precondition(recoveredResult == .complete, "domain rejection must return to the model")
        await recoverable.close()

        let fatal = AgentTool(name: "propose_expense", label: "Proposal", description: "Test", parameters: schema) { _ in
            throw NSError(domain: "storage", code: 1, userInfo: [NSLocalizedDescriptionKey: "disk full"])
        }
        let failing = try AgentSession(configuration: plainConfiguration, tools: [fatal], scriptURL: script)
        let failure = try await failing.prompt("fail")
        precondition(failure == .failed("disk full"), "host errors must fail the run: \(failure)")
        await failing.close()

        let badCheckpoint = try AgentSession(configuration: plainConfiguration, tools: [tool], scriptURL: script, checkpoint: { checkpoint in
            if checkpoint.entry.message.role == .assistant { throw AgentToolError("checkpoint failed") }
        })
        let checkpointResult = try await badCheckpoint.prompt("checkpoint")
        precondition(checkpointResult == .failed("checkpoint failed"))
        await badCheckpoint.close()
        await evidence.assertSuccess()

        var rejected = AgentHooks()
        rejected.transformContext = { _ in throw AgentToolError("network hook failure") }
        let hookFailure = try AgentSession(configuration: plainConfiguration, hooks: [rejected], scriptURL: script)
        let hookResult = try await hookFailure.prompt("hook")
        precondition(hookResult == .failed("network hook failure"))
        await hookFailure.close()

        let cancellation = SDKObservations()
        var waiting = AgentHooks()
        waiting.transformContext = { context in try await cancellation.waitInHook(); return context.messages }
        let cancellable = try AgentSession(configuration: plainConfiguration, hooks: [waiting], scriptURL: script)
        let running = Task { try await cancellable.prompt("cancel") }
        for _ in 0..<200 {
            if await cancellation.hookStarted { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let started = await cancellation.hookStarted
        precondition(started)
        do { _ = try await cancellable.prompt("concurrent"); preconditionFailure("accepted concurrent run") }
        catch AgentError.busy {}
        running.cancel()
        let cancelled = try await running.value
        precondition(cancelled == .aborted)
        for _ in 0..<200 {
            if await cancellation.hookCancelled { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let hookCancelled = await cancellation.hookCancelled
        precondition(hookCancelled)
        await cancellable.close()
        do { _ = try await cancellable.prompt("closed"); preconditionFailure("accepted closed session") }
        catch AgentError.closed {}
        do { _ = try AgentSnapshot(data: Data(#"{"version":2,"entries":[]}"#.utf8)); preconditionFailure("accepted unknown snapshot") }
        catch AgentError.invalidConfiguration {}
        print("PASS: Swift SDK typed tools/events, ordered hooks, snapshots/restore, checkpoint barrier, fatal host errors, cancellation, busy/closed")
    }
}
