import AppDiagnostics
import Foundation
import Security

// Shared with the Location Push extension, which runs without the app: the trips it may answer for, the relay address and the device token live in the app group.
enum CompanionShare {
    static let group = "group.dev.innei.musubicho"
    static let notificationLedgerKey = "companionsLedgerId"
    private static let service = "dev.innei.musubicho.relay"
    private static let urlKey = "companions.relayBaseURL"
    private static let reportableKey = "companions.reportable"
    private static let pendingStopsKey = "companions.pendingStops"
    private static let peopleKey = "companions.people"
    private static let tripsKey = "companions.trips"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    static func isSharing(_ ledgerId: String) -> Bool {
        defaults?.object(forKey: "companions.share.\(ledgerId)") as? Bool ?? true
    }

    static func setSharing(_ sharing: Bool, ledgerId: String) {
        defaults?.set(sharing, forKey: "companions.share.\(ledgerId)")
    }

    // Only trips in progress, synced, shared and switched on; anything else must not reveal a position, whoever asks.
    static func setReportable(_ ledgerIds: Set<String>) {
        defaults?.set(ledgerIds.sorted(), forKey: reportableKey)
    }

    static func isReportable(_ ledgerId: String) -> Bool {
        (defaults?.stringArray(forKey: reportableKey) ?? []).contains(ledgerId)
    }

    static func setDirectory(people: [String: String], trips: [String: String]) {
        defaults?.set(people, forKey: peopleKey)
        defaults?.set(trips, forKey: tripsKey)
    }

    static func personName(_ deviceId: String) -> String? {
        (defaults?.dictionary(forKey: peopleKey) as? [String: String])?[deviceId]
    }

    static func tripName(_ ledgerId: String) -> String? {
        (defaults?.dictionary(forKey: tripsKey) as? [String: String])?[ledgerId]
    }

    static var pendingStops: Set<String> {
        get { Set(defaults?.stringArray(forKey: pendingStopsKey) ?? []) }
        set { defaults?.set(newValue.sorted(), forKey: pendingStopsKey) }
    }

    static var relayBaseURL: URL? {
        get { defaults?.string(forKey: urlKey).flatMap(URL.init(string:)) }
        set { defaults?.set(newValue?.absoluteString, forKey: urlKey) }
    }

    private static var serverVersion: String {
        "\(relayBaseURL?.absoluteString ?? ""):\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")"
    }

    static var serverRequiresUpgrade: Bool {
        get { defaults?.string(forKey: "companions.serverUpgrade") == serverVersion }
        set { defaults?.set(newValue ? serverVersion : nil, forKey: "companions.serverUpgrade") }
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccessGroup as String: group]
    }

    static func syncToken(_ token: String?) {
        guard token != self.token() else { return }
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        var item = query
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func token() -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func share(ledgerId: String, latitude: Double, longitude: Double, accuracy: Double, at: Date) async -> Bool {
        guard !serverRequiresUpgrade, let base = relayBaseURL, let token = token() else { return false }
        var request = URLRequest(url: base.appending(path: "api/ledgers/\(ledgerId)/location"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0", forHTTPHeaderField: "X-Nyatabi-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["latitude": latitude, "longitude": longitude, "accuracy": accuracy,
                                   "at": at.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let status = (try? await NetworkDiagnostics.data(for: request, session: .shared, operation: "locationPush.upload"))?.1 as? HTTPURLResponse
        if status?.statusCode == 426 { serverRequiresUpgrade = true }
        return status?.statusCode == 204
    }
}
