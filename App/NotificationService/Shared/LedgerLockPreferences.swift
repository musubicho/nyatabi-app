import Foundation

enum LedgerLockPreferences {
    static let key = "privacy.lockedLedgers"
    static var defaults: UserDefaults { UserDefaults(suiteName: "group.dev.innei.musubicho") ?? .standard }
    static var ids: Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }

    static func save(_ ids: Set<String>) {
        defaults.set(ids.sorted(), forKey: key)
    }
}
