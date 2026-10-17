import Foundation
import LedgerSync
import Observation

@MainActor @Observable
final class GroupAgentSync {
    struct State: Equatable {
        var signedIn: Bool
        var cloudAI: Bool
    }

    typealias Send = (_ suggestions: Bool?, _ cloudAI: Bool) async throws -> GroupAgentSettings

    static let shared = GroupAgentSync(
        send: { try await AppServices.relay.setGroupAgent(suggestions: $0, cloudAI: $1) },
        state: { State(signedIn: AccountModel.shared.isSignedIn && !AppServices.relay.compatibility.requiresUpgrade, cloudAI: AISource.groupAgentReady) }
    )

    private(set) var suggestions: Bool?
    @ObservationIgnored private var serverCloudAI: Bool?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let send: Send
    @ObservationIgnored private let state: () -> State

    init(send: @escaping Send, state: @escaping () -> State) {
        self.send = send
        self.state = state
    }

    func start() {
        guard !started else { return }
        started = true
        observeReadiness()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.reconcile() }
        }
    }

    func adopt(_ account: RelayAccount) {
        suggestions = account.groupSuggestions
        serverCloudAI = account.cloudAI
        Task { await reconcile() }
    }

    func reset() {
        generation += 1
        suggestions = nil
        serverCloudAI = nil
    }

    func reconcile() async {
        if busy { dirty = true; return }
        busy = true
        defer { release() }
        repeat {
            dirty = false
            let current = state()
            guard current.signedIn, let known = serverCloudAI, known != current.cloudAI else { continue }
            let token = generation
            do {
                let settings = try await send(suggestions, current.cloudAI)
                if token == generation { apply(settings) }
            } catch {
                return
            }
        } while dirty
    }

    func setSuggestions(_ value: Bool) async throws {
        generation += 1
        let token = generation
        let previous = suggestions
        suggestions = value
        while busy { await withCheckedContinuation { waiters.append($0) } }
        guard token == generation else { return }
        busy = true
        defer {
            release()
            if dirty { Task { await reconcile() } }
        }
        do {
            let settings = try await send(value, state().cloudAI)
            if token == generation { apply(settings) }
        } catch {
            if token == generation { suggestions = previous }
            throw error
        }
    }

    private func release() {
        busy = false
        let resumed = waiters
        waiters.removeAll()
        resumed.forEach { $0.resume() }
    }

    private func apply(_ settings: GroupAgentSettings) {
        suggestions = settings.groupSuggestions
        serverCloudAI = settings.cloudAI
    }

    private func observeReadiness() {
        withObservationTracking {
            _ = state()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeReadiness()
                await self?.reconcile()
            }
        }
    }
}

enum GroupSuggestionsSetting {
    static func isEnabled(aiEnabled: Bool, source: AISource, signedIn: Bool) -> Bool { aiEnabled && source == .cloud && signedIn }

    static func isOn(stored: Bool?, isPro: Bool) -> Bool { stored ?? isPro }

    static func footer(enabled: Bool, source: AISource, signedIn: Bool) -> String {
        if !enabled { return String(localized: "Turn on AI Features to use Musubi in group chats.") }
        if source != .cloud { return String(localized: "Musubi in group chats needs Nyatabi Cloud.") }
        if !signedIn { return String(localized: "Sign in to use Musubi in group chats.") }
        return String(localized: "When your group talks about expenses or plans, Musubi can offer help. Only you see the offer until you tap it.")
    }
}
