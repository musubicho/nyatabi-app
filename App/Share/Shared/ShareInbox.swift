import Foundation

enum ShareInbox {
    static let group = "group.dev.innei.musubicho"
    static let pageLimit = 4

    struct Ledger: Codable, Hashable, Identifiable, Sendable {
        var id: String
        var name: String
        var isTrip: Bool
        var detail: String?
    }

    struct Ledgers: Codable, Sendable {
        var ledgers: [Ledger]
        var defaultId: String?
    }

    struct Item: Codable, Sendable {
        var ledgerId: String?
        var note: String
        var pages: [String]
        var createdAt: Date
    }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static var inbox: URL? { container?.appending(path: "ShareInbox", directoryHint: .isDirectory) }
    static var ledgersFile: URL? { container?.appending(path: "share-ledgers.json") }
    static let itemFile = "item.json"

    static func openURL(_ id: UUID) -> URL {
        URL(string: "nyatabi://share/\(id.uuidString)")!
    }

    static func readLedgers() -> Ledgers? {
        guard let file = ledgersFile, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Ledgers.self, from: data)
    }
}
