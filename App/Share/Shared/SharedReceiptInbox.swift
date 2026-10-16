import Foundation
import LedgerPersistence

enum SharedReceiptInbox {
    static var root: URL? { ShareInbox.container?.appending(path: "ConfirmedReceipts", directoryHint: .isDirectory) }
    static let marker = "confirmed.json"
    private struct Envelope: Codable {
        var receipt: ConfirmedReceipt
        var pageCount: Int
    }

    static func save(_ receipt: ConfirmedReceipt, pages: [Data], in root: URL? = root) throws {
        guard let root, (1...ReceiptPage.limit).contains(pages.count), pages.allSatisfy({ !$0.isEmpty }) else { throw ShareReceiptError.inboxUnavailable }
        let directory = root.appending(path: receipt.id.description, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The marker is last: the app never imports a partially written receipt.
        for (index, data) in pages.enumerated() {
            try data.write(to: directory.appending(path: "page-\(index)"), options: [.atomic, .completeFileProtection])
        }
        try JSONEncoder().encode(Envelope(receipt: receipt, pageCount: pages.count)).write(to: directory.appending(path: marker), options: [.atomic, .completeFileProtection])
    }

    static func pending(in root: URL? = root) -> [URL] {
        guard let root, let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return files.filter { FileManager.default.fileExists(atPath: $0.appending(path: marker).path) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func read(_ directory: URL) throws -> (ConfirmedReceipt, [Data]) {
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: directory.appending(path: marker)))
        let receipt = envelope.receipt
        guard receipt.id.description == directory.lastPathComponent, (1...ReceiptPage.limit).contains(envelope.pageCount) else { throw ShareReceiptError.inboxMismatch }
        var pages: [Data] = []
        for index in 0..<envelope.pageCount {
            let file = directory.appending(path: "page-\(index)")
            pages.append(try Data(contentsOf: file))
        }
        guard !pages.isEmpty else { throw ShareReceiptError.inboxEmpty }
        return (receipt, pages)
    }
}
