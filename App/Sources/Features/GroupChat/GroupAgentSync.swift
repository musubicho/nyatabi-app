import Foundation
import LedgerSync
import Observation

@MainActor @Observable
final class GroupAgentSync {
    struct State: Equatable {
        var signedIn: Bool
        var cloudAI: Bool
    }

    typealias Send = (_ cloudAI: Bool) async throws -> GroupAgentSettings

    static let shared = GroupAgentSync(
        send: { try await AppServices.relay.setGroupAgent(cloudAI: $0) },
        state: { State(signedIn: AccountModel.shared.isSignedIn && !AppServices.relay.compatibility.requiresUpgrade, cloudAI: AISource.groupAgentReady) }
    )

    @ObservationIgnored private var serverCloudAI: Bool?
    @ObservationIgnored private var busy = false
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
        serverCloudAI = account.cloudAI
        Task { await reconcile() }
    }

    func reset() {
        generation += 1
        serverCloudAI = nil
    }

    func reconcile() async {
        if busy { dirty = true; return }
        busy = true
        defer { busy = false }
        repeat {
            dirty = false
            let current = state()
            guard current.signedIn, let known = serverCloudAI, known != current.cloudAI else { continue }
            let token = generation
            do {
                let settings = try await send(current.cloudAI)
                if token == generation { apply(settings) }
            } catch {
                return
            }
        } while dirty
    }

    private func apply(_ settings: GroupAgentSettings) {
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

enum GroupAgentSetting {
    static func isEnabled(aiEnabled: Bool, source: AISource, signedIn: Bool) -> Bool { aiEnabled && source == .cloud && signedIn }

    static func footer(enabled: Bool, source: AISource, signedIn: Bool) -> String {
        if !enabled { return String(localized: "Turn on AI Features to use Musubi in group chats.") }
        if source != .cloud { return String(localized: "Musubi in group chats needs Nyatabi Cloud.") }
        if !signedIn { return String(localized: "Sign in to use Musubi in group chats.") }
        return String(localized: "Mention @Musubi in the group chat to ask for help with expenses, plans, and places.")
    }
}
