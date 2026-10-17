import Foundation
import LedgerPersistence
import LedgerSync
import StoreKit
import Synchronization

enum DeveloperMode {
    static let enabledKey = "developer.enabled"
    static let loginBackdropKey = "debug.loginBackdrop"
    static let sandboxKey = "developer.sandbox"
    private static let syncResetKey = "developer.syncResetPending"
    private static let lastRelayKey = "developer.lastRelay"
    private static let testFlight = Mutex(false)
    private static let preparation = Task {
        #if !DEBUG
        if case .verified(let transaction) = try? await AppTransaction.shared {
            testFlight.withLock { $0 = transaction.environment == .sandbox }
        }
        #endif
    }

    // Resolve once before opening the launch-time store or honoring any developer preferences.
    static func prepare() async { await preparation.value }

    static var isAvailable: Bool {
        #if DEBUG || DEV
        true
        #else
        testFlight.withLock { $0 }
        #endif
    }

    static var isEnabled: Bool {
        guard isAvailable else { return false }
        #if DEBUG || DEV
        return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
        #else
        return UserDefaults.standard.bool(forKey: enabledKey)
        #endif
    }

    @MainActor static func enable() {
        guard isAvailable else { return }
        UserDefaults.standard.set(true, forKey: enabledKey)
        SyncInspection.refresh()
    }

    @MainActor static func disable() {
        let defaults = UserDefaults.standard
        setServer(nil)
        defaults.removeObject(forKey: AISource.debugKey)
        defaults.removeObject(forKey: loginBackdropKey)
        defaults.removeObject(forKey: sandboxKey)
        defaults.removeObject(forKey: SocketOverlay.key)
        defaults.set(false, forKey: enabledKey)
        try? AppServices.store.clearUsage()
        SyncInspection.refresh()
    }

    static var serverOverride: String? {
        guard isAvailable else { return nil }
        return UserDefaults.standard.string(forKey: AppServices.relayURLKey)
    }

    // The relay URL is read once at launch, so the cursors and token of the old server are dropped on the next launch, before sync starts.
    static func setServer(_ raw: String?) {
        guard isAvailable, !isSandbox else { return }
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed?.isEmpty == false ? trimmed : nil
        guard value != serverOverride else { return }
        if let value, URL(string: value)?.host == nil { return }
        UserDefaults.standard.set(value, forKey: AppServices.relayURLKey)
        UserDefaults.standard.set(true, forKey: syncResetKey)
    }

    // The store is chosen once at launch; this stays the launch-time value after the switch flips.
    static let isSandbox: Bool = {
        isAvailable && UserDefaults.standard.bool(forKey: sandboxKey)
    }()

    static var sandboxRequested: Bool {
        get {
            isAvailable && UserDefaults.standard.bool(forKey: sandboxKey)
        }
        set {
            guard isAvailable else { return }
            UserDefaults.standard.set(newValue, forKey: sandboxKey)
        }
    }

    static var syncResetPending: Bool {
        isAvailable && !isSandbox && UserDefaults.standard.bool(forKey: syncResetKey)
    }

    static var restartPending: Bool {
        sandboxRequested != isSandbox || syncResetPending
    }

    // Debug builds defaulted to localhost:3000 before they defaulted to production, so an install with no record was talking to localhost.
    static func noteRelay(_ url: URL) {
        let defaults = UserDefaults.standard
        #if DEBUG && !DEV
        let previous = defaults.string(forKey: lastRelayKey) ?? "http://localhost:3000"
        #else
        let previous = defaults.string(forKey: lastRelayKey)
        #endif
        defaults.set(url.absoluteString, forKey: lastRelayKey)
        guard isAvailable, RelayEndpoint.changed(from: previous, to: url) else { return }
        defaults.set(true, forKey: syncResetKey)
    }

    static func resetSyncIfPending(_ store: LedgerStore) {
        guard syncResetPending else { return }
        try? store.detachAccount(soloLedgerIds: (try? store.syncLedgers().map(\.ledgerId)) ?? [])
        try? AppServices.groupStore.wipe()
        UserDefaults.standard.removeObject(forKey: RelayClient.tokenKey)
        UserDefaults.standard.removeObject(forKey: syncResetKey)
    }
}
