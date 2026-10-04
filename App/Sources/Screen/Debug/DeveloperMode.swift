import Foundation
import LedgerPersistence
import LedgerSync

enum DeveloperMode {
    static let enabledKey = "developer.enabled"
    static let loginBackdropKey = "debug.loginBackdrop"
    static let sandboxKey = "developer.sandbox"
    private static let syncResetKey = "developer.syncResetPending"

    static var isAvailable: Bool {
        #if DEBUG
        true
        #else
        Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }

    static var isEnabled: Bool {
        guard isAvailable else { return false }
        #if DEBUG
        return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
        #else
        return UserDefaults.standard.bool(forKey: enabledKey)
        #endif
    }

    static func enable() {
        guard isAvailable else { return }
        UserDefaults.standard.set(true, forKey: enabledKey)
    }

    static func disable() {
        let defaults = UserDefaults.standard
        setServer(nil)
        defaults.removeObject(forKey: AISource.debugKey)
        defaults.removeObject(forKey: loginBackdropKey)
        defaults.removeObject(forKey: sandboxKey)
        defaults.set(false, forKey: enabledKey)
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

    static func resetSyncIfPending(_ store: LedgerStore) {
        guard syncResetPending else { return }
        try? store.detachAccount(soloLedgerIds: (try? store.syncLedgers().map(\.ledgerId)) ?? [])
        UserDefaults.standard.removeObject(forKey: RelayClient.tokenKey)
        UserDefaults.standard.removeObject(forKey: syncResetKey)
    }
}
