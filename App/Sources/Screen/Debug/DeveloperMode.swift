import Foundation
import LedgerPersistence
import LedgerSync

enum DeveloperMode {
    static let enabledKey = "developer.enabled"
    static let loginBackdropKey = "debug.loginBackdrop"
    private static let syncResetKey = "developer.syncResetPending"

    static var isEnabled: Bool {
        #if DEBUG
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
        #else
        UserDefaults.standard.bool(forKey: enabledKey)
        #endif
    }

    static func enable() {
        UserDefaults.standard.set(true, forKey: enabledKey)
    }

    static func disable() {
        let defaults = UserDefaults.standard
        setServer(nil)
        defaults.removeObject(forKey: AISource.debugKey)
        defaults.removeObject(forKey: loginBackdropKey)
        defaults.set(false, forKey: enabledKey)
    }

    static var serverOverride: String? {
        UserDefaults.standard.string(forKey: AppServices.relayURLKey)
    }

    // The relay URL is read once at launch, so the cursors and token of the old server are dropped on the next launch, before sync starts.
    static func setServer(_ raw: String?) {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed?.isEmpty == false ? trimmed : nil
        guard value != serverOverride else { return }
        if let value, URL(string: value)?.host == nil { return }
        UserDefaults.standard.set(value, forKey: AppServices.relayURLKey)
        UserDefaults.standard.set(true, forKey: syncResetKey)
    }

    static var restartPending: Bool {
        UserDefaults.standard.bool(forKey: syncResetKey)
    }

    static func resetSyncIfPending(_ store: LedgerStore) {
        guard restartPending else { return }
        try? store.detachAccount(soloLedgerIds: (try? store.syncLedgers().map(\.ledgerId)) ?? [])
        UserDefaults.standard.removeObject(forKey: RelayClient.tokenKey)
        UserDefaults.standard.removeObject(forKey: syncResetKey)
    }
}
