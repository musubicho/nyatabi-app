import AgentClient
import Foundation
import LedgerDomain

// The cards this chat runs on this device, each in its own QuickJS session, started on the first tap and closed when the card
// settles. The latest few stay; an older one restarts from its saved hooks when it is used again.
@MainActor
final class UICardRuns {
    final class Run {
        let session: CardSession
        var tree: [CardSession.Node]
        var hooks: AgentValue?
        var loaded = false
        var failed = false
        var used = Date()

        init(program: String, tree: [CardSession.Node], hooks: AgentValue?) {
            session = CardSession(program: program)
            self.tree = tree
            self.hooks = hooks
        }
    }

    static let kept = 6
    private var runs: [EntityID: Run] = [:]

    func existing(_ id: EntityID) -> Run? { runs[id] }

    func close(_ id: EntityID) {
        guard let run = runs.removeValue(forKey: id) else { return }
        Task { await run.session.close() }
    }

    // Loads the card where the user left it (its data, this device's settings, its saved hooks) the first time, then runs the step.
    // A step that fails marks the card: it keeps its last good tree and says it ran into a problem.
    func perform<T: Sendable>(_ id: EntityID, _ payload: UICardPayload, scope: CardSession.Scope, settings: @MainActor () -> [String: AgentValue],
                              _ step: @Sendable (CardSession) async throws -> T) async throws -> T {
        let run = runs[id] ?? start(id, payload)
        run.used = Date()
        do {
            if !run.loaded {
                let render = try await run.session.render(data: payload.data, settings: settings(), hooks: run.hooks ?? payload.hooks, scope: scope)
                run.tree = render.tree
                run.hooks = render.hooks
                run.loaded = true
            }
            return try await step(run.session)
        } catch {
            run.failed = true
            throw error
        }
    }

    func store(_ id: EntityID, tree: [CardSession.Node], hooks: AgentValue) {
        runs[id]?.tree = tree
        runs[id]?.hooks = hooks
        runs[id]?.failed = false
    }

    private func start(_ id: EntityID, _ payload: UICardPayload) -> Run {
        let run = Run(program: payload.program, tree: payload.tree, hooks: payload.hooks)
        runs[id] = run
        if runs.count > Self.kept, let oldest = runs.min(by: { $0.value.used < $1.value.used })?.key { close(oldest) }
        return run
    }
}

// Drafts of show_card cards while the model writes them: each frame's program rendered with placeholder data. A frame that does not
// render keeps the last one that did; a newer frame for the same place wins over an older one still rendering.
@MainActor
final class UICardDrafts {
    private var generation: [Int: Int] = [:]
    private var programs: [Int: String] = [:]

    struct Draft: Decodable {
        var head: UICardPayload.Head
        var program: String
    }

    func render(_ draft: Draft, index: Int) async -> String? {
        guard programs[index] != draft.program else { return nil }
        programs[index] = draft.program
        let mine = (generation[index] ?? 0) + 1
        generation[index] = mine
        let session = CardSession(program: draft.program)
        defer { Task { await session.close() } }
        guard let render = try? await session.render(draft: true), generation[index] == mine else { return nil }
        let payload: [String: AgentValue] = [
            "v": .number(1), "head": try? AgentValue(draft.head), "program": .string(draft.program), "tree": try? AgentValue(render.tree),
            "hooks": render.hooks, "compact": .bool(false),
        ].compactMapValues { $0 }
        return (try? JSONEncoder().encode(AgentValue.object(payload))).map { String(decoding: $0, as: UTF8.self) }
    }

    func reset() {
        generation = [:]
        programs = [:]
    }
}
