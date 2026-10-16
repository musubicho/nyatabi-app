import LedgerPersistence
import AgentClient
import Foundation
import LedgerDomain
import LedgerSync
import Observation

enum LobeHub {
    static let clientId: String = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-lobehub-client-id"), arguments.indices.contains(index + 1) { return arguments[index + 1] }
        #endif
        return "lca_H8uzS6VCzE95NasjGTKpOJQ0"
    }()

    static let modelIds = ["deepseek-flash", "gemini-3.8-flash", "claude-sonnet-5-5"]

    static let refreshAccount = "lobehub.refresh"
    private static let modelKey = "lobehub.model"

    static let client: LobeHubClient = {
        var injected: String?
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-lobehub-access-token"), arguments.indices.contains(index + 1) {
            injected = arguments[index + 1]
            Keychain.write("debug-injected", account: refreshAccount)
        }
        #endif
        return LobeHubClient(clientId: clientId, accessToken: injected,
                             loadRefreshToken: { refreshToken() },
                             saveRefreshToken: { token in
                                 do {
                                     try ShareCredentials.setSecret(token, account: ShareCredentials.refreshAccount)
                                     Keychain.write("", account: refreshAccount)
                                 } catch { Keychain.write(token ?? "", account: refreshAccount) }
                             })
    }()

    private static func refreshToken() -> String? {
        if let shared = ShareCredentials.secret(ShareCredentials.refreshAccount) { return shared }
        guard let legacy = Keychain.read(account: refreshAccount), !legacy.isEmpty else { return nil }
        do {
            try ShareCredentials.setSecret(legacy, account: ShareCredentials.refreshAccount)
            Keychain.write("", account: refreshAccount)
        } catch { return legacy }
        return legacy
    }

    static var storedModel: LobeHubModel? {
        UserDefaults.standard.data(forKey: modelKey).flatMap { try? JSONDecoder().decode(LobeHubModel.self, from: $0) }
    }

    static func store(_ model: LobeHubModel) {
        UserDefaults.standard.set(try? JSONEncoder().encode(model), forKey: modelKey)
    }

    static func availableModels() async throws -> [LobeHubModel] {
        let served = try await client.models()
        return modelIds.compactMap { id in served.first { $0.id == id } }
    }

    static func selectedModel() async throws -> LobeHubModel {
        if let storedModel { return storedModel }
        guard let first = try await availableModels().first else { throw LobeHubError.noModels }
        store(first)
        return first
    }
}

enum LocalAgent {
    static func credentials(conversationId: EntityID) async throws -> (model: AgentModel, apiKey: String) {
        try await AIPrivacy.shared.require()
        if await AISource.current == .lobehub {
            let chosen = try await LobeHub.selectedModel()
            var model = AgentModel(id: chosen.id, api: .lobehub, baseURL: LobeHub.client.baseURL,
                                   contextWindow: chosen.contextWindow, maxTokens: chosen.maxOutput)
            model.name = chosen.name
            return (model, try await LobeHub.client.accessToken())
        }
        let settings = AgentSettings.load()
        return (try settings.configuration(conversationId: conversationId, systemPrompt: "").model, settings.apiKey)
    }

    // A token LobeHub rejected before its local expiry would otherwise be reused until it lapses.
    static func recover(from failure: String?) {
        guard failure == "lobehubAuth" else { return }
        Task { _ = try? await LobeHub.client.accessToken(forceRefresh: true) }
    }
}

@MainActor @Observable
final class LobeHubAccount {
    static let shared = LobeHubAccount()

    private(set) var isSignedIn = LobeHub.client.isSignedIn
    private(set) var info: LobeHubAccountInfo?
    private(set) var models: [LobeHubModel] = []
    private(set) var selectedId = LobeHub.storedModel?.id
    var verificationURL: URL?
    var message: String?
    private var polling: Task<Void, Never>?

    func signIn(onConnected: @escaping @MainActor () -> Void) {
        message = nil
        polling?.cancel()
        polling = Task {
            do {
                let login = try await LobeHub.client.startDeviceLogin()
                verificationURL = login.verificationURL
                var interval = login.interval
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(interval))
                    switch try await LobeHub.client.poll(login) {
                    case .pending: continue
                    case .slowDown: interval += 5
                    case .connected:
                        verificationURL = nil
                        isSignedIn = true
                        onConnected()
                        return
                    case .denied:
                        verificationURL = nil
                        message = String(localized: "LobeHub authorization was canceled")
                        return
                    case .expired:
                        verificationURL = nil
                        message = String(localized: "Sign-in expired. Please sign in again.")
                        return
                    }
                }
            } catch is CancellationError {
            } catch {
                verificationURL = nil
                message = NetworkFailure.message(error)
            }
        }
    }

    func cancelSignIn() {
        polling?.cancel()
        polling = nil
        verificationURL = nil
    }

    func refresh() async {
        isSignedIn = LobeHub.client.isSignedIn
        guard isSignedIn else { return }
        info = try? await LobeHub.client.account()
        if let served = try? await LobeHub.availableModels() { models = served }
        if selectedId == nil, let first = models.first { select(first) }
        isSignedIn = LobeHub.client.isSignedIn
    }

    func select(_ model: LobeHubModel) {
        LobeHub.store(model)
        selectedId = model.id
    }

    func signOut() async {
        AIPrivacy.shared.stopAll()
        Keychain.write("", account: "lobehub.subject")
        await LobeHub.client.signOut()
        isSignedIn = false
        info = nil
    }
}
