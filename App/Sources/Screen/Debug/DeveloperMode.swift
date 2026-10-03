import Foundation
import LedgerPersistence
import LedgerSync

enum DeveloperMode {
    static let enabledKey = "developer.enabled"
    static let loginBackdropKey = "debug.loginBackdrop"
    static let sandboxKey = "developer.sandbox"
    private static let syncResetKey = "developer.syncResetPending"

    static var isEnabled: Bool {
        #if DEBUG
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
        #else
        false
        #endif
    }

    static func enable() {
        #if DEBUG
        UserDefaults.standard.set(true, forKey: enabledKey)
        #endif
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
        #if DEBUG
        UserDefaults.standard.string(forKey: AppServices.relayURLKey)
        #else
        nil
        #endif
    }

    // The relay URL is read once at launch, so the cursors and token of the old server are dropped on the next launch, before sync starts.
    static func setServer(_ raw: String?) {
        #if DEBUG
        guard !isSandbox else { return }
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed?.isEmpty == false ? trimmed : nil
        guard value != serverOverride else { return }
        if let value, URL(string: value)?.host == nil { return }
        UserDefaults.standard.set(value, forKey: AppServices.relayURLKey)
        UserDefaults.standard.set(true, forKey: syncResetKey)
        #endif
    }

    // The store is chosen once at launch; this stays the launch-time value after the switch flips.
    static let isSandbox: Bool = {
        #if DEBUG
        UserDefaults.standard.bool(forKey: sandboxKey)
        #else
        false
        #endif
    }()

    static var sandboxRequested: Bool {
        get {
            #if DEBUG
            UserDefaults.standard.bool(forKey: sandboxKey)
            #else
            false
            #endif
        }
        set {
            #if DEBUG
            UserDefaults.standard.set(newValue, forKey: sandboxKey)
            #endif
        }
    }

    static var syncResetPending: Bool {
        #if DEBUG
        !isSandbox && UserDefaults.standard.bool(forKey: syncResetKey)
        #else
        false
        #endif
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
