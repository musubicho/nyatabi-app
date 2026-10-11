import Foundation
import LedgerPersistence
import LedgerSync

extension AppServices {
    static let relayURLKey = "relayBaseURL"
    static let inviteHost = "api.nyatabi.app"

    static let relayBaseURL: URL = {
        if let raw = DeveloperMode.serverOverride, let url = URL(string: raw) { return url }
        #if DEBUG
        if let raw = Bundle.main.object(forInfoDictionaryKey: "QARelayBaseURL") as? String, let url = URL(string: raw) { return url }
        return URL(string: "http://localhost:3000")!
        #else
        guard let url = URL(string: "https://\(inviteHost)") else { preconditionFailure("invalid invite host \(inviteHost)") }
        return url
        #endif
    }()

    static let relay = RelayClient(baseURL: relayBaseURL, actorId: actorId, isSandbox: DeveloperMode.isSandbox)
    @MainActor private static var syncTask: Task<Void, Never>?

    @MainActor static func stopSync() async {
        syncTask?.cancel()
        await sync.shutdown()
        await syncTask?.value
        syncTask = nil
    }

    @MainActor static func startSyncIfNeeded() {
        guard AccountModel.shared.isSignedIn || !((try? store.syncLedgers()) ?? []).isEmpty else { return }
        startSync()
    }

    @MainActor static func startSync() {
        guard !DeveloperMode.isSandbox, !isRestoring, !needsDataRecovery, syncTask == nil,
              !ProcessInfo.processInfo.arguments.contains("-debug-hold-sync") else { return }
        let engine = sync
        syncTask = Task.detached {
            await CompanionLocations.listen(to: engine)
            await engine.onRefused { refusal in Task { @MainActor in SyncRefusalNotice.show(refusal) } }
            await engine.run()
        }
    }

    static func inviteURL(token: String) -> URL {
        guard let base = URL(string: "https://\(inviteHost)/join/") else { preconditionFailure("invalid invite host \(inviteHost)") }
        return base.appending(path: token)
    }

    static func joinToken(from url: URL) -> String? {
        if url.scheme == "nyatabi", url.host == "join" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "token" }?.value
        }
        guard url.host == inviteHost, url.pathComponents.count == 3, url.pathComponents[1] == "join" else { return nil }
        return url.pathComponents[2]
    }

    static func syncMessage(for error: Error) -> String {
        switch error as? RelayError {
        case .gone: String(localized: "This invite has expired. Ask them to share it again.")
        case .offline: String(localized: "No network connection. Connect and try again.")
        case .identityLost: String(localized: "This device's sync identity is no longer valid.")
        case .membershipRemoved: String(localized: "You're no longer a member.")
        case .forbidden: String(localized: "Sign-in expired. Please sign in again.")
        case .sandbox: String(localized: "Not available with sample data.")
        default: NetworkFailure.message(error)
        }
    }
}
