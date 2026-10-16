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
    var clientId: String?
    var generation = UUID()

    static let account = "receipt.configuration"
    static let refreshAccount = "lobehub.refresh"

    static func load() throws -> Self {
        guard let value = secret(account), let data = value.data(using: .utf8) else { throw ShareReceiptError.setup }
        return try JSONDecoder().decode(Self.self, from: data)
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
            guard status == errSecSuccess || status == errSecItemNotFound else { throw ShareReceiptError.storage }
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw ShareReceiptError.storage }
    }
}

enum ShareReceiptError: LocalizedError {
    case setup, storage, permission, changed, noDraft(String)

    var errorDescription: String? {
        switch self {
        case .setup: String(localized: "Open Nyatabi once to set up receipt sharing, then try again.")
        case .storage: String(localized: "Couldn't save the receipt. Please try again.")
        case .permission: String(localized: "Allow AI data sharing in Nyatabi Settings → Privacy, then try again.")
        case .changed: String(localized: "Your account or AI settings changed. Please share the receipt again.")
        case .noDraft(let message): message.isEmpty ? String(localized: "Couldn't read this receipt. Try again with a clearer image.") : message
        }
    }
}
