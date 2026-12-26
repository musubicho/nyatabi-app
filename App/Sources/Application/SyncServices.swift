import Foundation
import LedgerPersistence
import LedgerSync

extension AppServices {
    static let relayURLKey = "relayBaseURL"

    static let relayBaseURL: URL = {
        #if DEV
        let local = Bundle.main.object(forInfoDictionaryKey: "DevRelayBaseURL") as? String
        #else
        let local: String? = nil
        #endif
        #if DEBUG
        let underTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        let underTests = false
        #endif
        return RelayEndpoint.resolve(override: DeveloperMode.serverOverride, local: local, underTests: underTests)
    }()

    static let relay = RelayClient(baseURL: relayBaseURL, actorId: actorId, isSandbox: DeveloperMode.isSandbox,
                                   compatibilityDefaults: UserDefaults(suiteName: CompanionShare.group))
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
        guard !DeveloperMode.isSandbox, !isRestoring, !needsDataRecovery, !relay.compatibility.requiresUpgrade, syncTask == nil,
              !ProcessInfo.processInfo.arguments.contains("-debug-hold-sync") else { return }
        let engine = sync
        syncTask = Task.detached {
            await CompanionLocations.listen(to: engine)
            await engine.onRefused { refusal in Task { @MainActor in SyncRefusalNotice.show(refusal) } }
            await engine.run()
        }
    }

    static func syncMessage(for error: Error) -> String {
        let text: String? = switch error as? RelayError {
        case .gone: String(localized: "This invite has expired. Ask them to share it again.")
        case .offline: String(localized: "No network connection. Connect and try again.")
        case .identityLost: String(localized: "This device's sync identity is no longer valid.")
        case .membershipRemoved: String(localized: "You're no longer a member.")
        case .sandbox: String(localized: "Not available with sample data.")
        default: nil
        }
        return text.map { NetworkFailure.withCode($0, error) } ?? NetworkFailure.message(error)
    }
}
