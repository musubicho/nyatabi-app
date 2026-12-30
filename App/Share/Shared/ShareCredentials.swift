import AgentClient
import Foundation
import LedgerDomain
import Security

struct ShareCredentials: Codable, Sendable {
    var actorId: EntityID
    var source: String
    var relayURL: URL
    var model: AgentModel?
    var token: String
    var generation = UUID()

    static let account = "receipt.configuration"
    // The LobeHub sign-in refresh token, kept in the shared keychain group.
    static let refreshAccount = "lobehub.refresh"

    static func load() throws -> Self {
        // Credentials an older version wrote for a source this one no longer runs (LobeHub AI) don't decode: set up again.
        guard let value = secret(account), let data = value.data(using: .utf8),
              let credentials = try? JSONDecoder().decode(Self.self, from: data) else { throw ShareReceiptError.setup }
        return credentials
    }

    func save() throws {
        try Self.setSecret(String(decoding: JSONEncoder().encode(self), as: UTF8.self), account: Self.account)
    }

    static func clear() { try? setSecret(nil, account: account) }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.innei.musubicho.share",
         kSecAttrAccessGroup as String: ShareInbox.group, kSecAttrAccount as String: account]
    }

    static func secret(_ account: String) -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setSecret(_ value: String?, account: String) throws {
        let query = query(account)
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ShareReceiptError.keychain(status) }
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw ShareReceiptError.keychain(status) }
    }
}

// Codes reach exported diagnostics; never renumber. Keychain failures report the (negative) OSStatus.
enum ShareReceiptError: LocalizedError, CustomNSError {
    case setup, permission, changed, noDraft(String), keychain(OSStatus), inboxUnavailable, inboxMismatch, inboxEmpty

    static var errorDomain: String { "Nyatabi.ShareReceiptError" }

    var errorCode: Int {
        switch self {
        case .setup: 1
        case .permission: 2
        case .changed: 3
        case .noDraft: 4
        case .inboxUnavailable: 5
        case .inboxMismatch: 6
        case .inboxEmpty: 7
        case .keychain(let status): Int(status)
        }
    }

    var errorDescription: String? {
        switch self {
        case .setup: String(localized: "Open Nyatabi once to set up receipt sharing, then try again.")
        case .keychain, .inboxUnavailable, .inboxMismatch, .inboxEmpty: String(localized: "Couldn't save the receipt. Please try again.")
        case .permission: String(localized: "Allow AI data sharing in Nyatabi Settings → Privacy, then try again.")
        case .changed: String(localized: "Your account or AI settings changed. Please share the receipt again.")
        case .noDraft(let message): message.isEmpty ? String(localized: "Couldn't read this receipt. Try again with a clearer image.") : message
        }
    }
}
