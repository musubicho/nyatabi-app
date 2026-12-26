import Foundation
import UniformTypeIdentifiers

enum ShareInbox {
    static let group = "group.dev.innei.musubicho"
    static let pageLimit = 4
    static let textLimit = 4000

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

    enum Content: Codable, Hashable, Sendable {
        case pages([String])
        case pdf(file: String, name: String)
        // A CSV, TSV or xlsx the assistant reads in the chat and can import.
        case table(file: String, name: String)
        case link(url: String, title: String?)
        case text(String)
    }

    struct Item: Codable, Hashable, Sendable {
        var ledgerId: String?
        var note: String
        var content: Content
        var createdAt: Date
    }

    enum Kind: Equatable { case pages, pdf, table, link, text }

    static let tableTypes: [UTType] = [.commaSeparatedText, .tabSeparatedText, UTType("org.openxmlformats.spreadsheetml.sheet")].compactMap { $0 }

    static func kind(of providers: [[String]]) -> Kind? {
        func any(_ type: UTType) -> Bool {
            providers.contains { $0.contains { UTType($0)?.conforms(to: type) == true } }
        }
        if any(.image) { return .pages }
        if any(.pdf) { return .pdf }
        if tableTypes.contains(where: any) { return .table }
        if any(.url) { return .link }
        if any(.plainText) { return .text }
        return nil
    }

    enum MapProvider: Equatable { case apple, google }

    struct PlacePreview: Equatable {
        var name: String?
        var address: String?
    }

    static func mapProvider(_ url: URL) -> MapProvider? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased() else { return nil }
        if ["maps.apple.com", "maps.apple"].contains(host) { return .apple }
        if ["maps.app.goo.gl", "maps.google.com"].contains(host) { return .google }
        if ["google.com", "www.google.com"].contains(host), url.path.hasPrefix("/maps") { return .google }
        if host == "goo.gl", url.path.hasPrefix("/maps") { return .google }
        return nil
    }

    static func placePreview(url: URL, text: String?) -> PlacePreview {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func query(_ names: String...) -> String? {
            names.lazy.compactMap { name in items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        }
        var preview = PlacePreview()
        switch mapProvider(url) {
        case .apple:
            preview = PlacePreview(name: query("name", "q"), address: query("address"))
        case .google:
            let parts = url.pathComponents
            if let index = parts.firstIndex(of: "place"), index + 1 < parts.count, !parts[index + 1].hasPrefix("@") {
                preview.name = parts[index + 1].replacingOccurrences(of: "+", with: " ")
            }
            preview.name = preview.name ?? query("q")
        case nil:
            break
        }
        if preview.name == nil, let text {
            let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && URL(string: $0)?.scheme == nil }
            preview.name = lines.first
            preview.address = preview.address ?? lines.dropFirst().first
        }
        return preview
    }

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static var inbox: URL? { container?.appending(path: "ShareInbox", directoryHint: .isDirectory) }
    static var ledgersFile: URL? { container?.appending(path: "share-ledgers.json") }
    static let itemFile = "item.json"

    static func openURL(_ id: UUID) -> URL {
        guard let url = URL(string: "nyatabi://share/\(id.uuidString)") else { preconditionFailure("invalid share URL for \(id)") }
        return url
    }

    static func readLedgers() -> Ledgers? {
        guard let file = ledgersFile, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Ledgers.self, from: data)
    }
}
