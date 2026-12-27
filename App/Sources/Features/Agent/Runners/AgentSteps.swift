import AgentClient
import Foundation

struct AgentStep: Equatable {
    enum State: Equatable { case running, done, failed }
    let name: String
    var state: State
    var count: Int?

    var title: String {
        state == .done && name.hasPrefix("propose_") ? String(localized: "Card created") : AgentStatus.tool(name).title ?? name
    }
}

// `planned` counts the calls a script's code spells out; loops can make more, so it is only a guide.
struct AgentProgress: Equatable {
    var steps: [AgentStep]
    var planned: Int
    var startedAt: Date

    var position: (index: Int, total: Int?) {
        let index = steps.firstIndex { $0.state == .running }.map { $0 + 1 } ?? steps.count
        return (max(index, 1), planned >= max(index, 1) && planned > 1 ? planned : nil)
    }
}

// A script keeps running across the poll calls that wait for it, so its steps outlive the repl call that started it.
struct AgentSteps {
    private struct Call { let id: String; let name: String; let arguments: AgentValue? }
    private struct Script { let id: String; let planned: Int; let startedAt: Date }

    private var call: Call?
    private var script: Script?
    private var steps: [AgentStep] = []
    private var stepIds: [String: Int] = [:]

    mutating func started(id: String, name: String, arguments: AgentValue?, at now: Date) {
        if let script, id.hasPrefix(script.id + ":") {
            stepIds[id] = steps.count
            steps.append(AgentStep(name: name, state: .running))
            return
        }
        call = Call(id: id, name: name, arguments: arguments)
        if name == "poll", script != nil { return }
        steps = []
        stepIds = [:]
        script = name == "repl" ? Script(id: id, planned: Self.plannedCalls(arguments), startedAt: now) : nil
    }

    // What the end of a call does to the draft cards: a read inside a script leaves the cards the script is writing; a card call
    // that failed drops its card, numbered among the script's card calls as the harness numbers them; one that worked leaves its
    // card for the stored card to take over; the script's end ends them all.
    @discardableResult
    mutating func ended(id: String, isError: Bool, count: Int?) -> ToolDraftUpdate? {
        if let index = stepIds[id] {
            steps[index].state = isError ? .failed : .done
            steps[index].count = count
            guard isError, steps[index].name.hasPrefix("propose_") else { return nil }
            return .drop(index: steps[..<index].count { $0.name.hasPrefix("propose_") })
        }
        if id == call?.id { call = nil }
        return .end
    }

    var status: AgentStatus? {
        guard let call else { return nil }
        guard let script else { return .tool(call.name, arguments: call.arguments) }
        let running = steps.last { $0.state == .running }
        let title = running?.title ?? AgentStatus.tool(call.name).title ?? ""
        return .working(title, progress: AgentProgress(steps: steps, planned: script.planned, startedAt: script.startedAt))
    }

    static func plannedCalls(_ arguments: AgentValue?) -> Int {
        guard case .string(let code)? = arguments?["code"] else { return 0 }
        return code.matches(of: /tools\.([a-z_]+)\s*\(/).filter { $0.output.1 != "describe" }.count
    }
}
