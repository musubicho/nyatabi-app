import ImageIO
import Observation
import UIKit
import UniformTypeIdentifiers

@MainActor @Observable
final class ShareModel {
    struct Page: Identifiable {
        let id = UUID()
        let data: Data
        let thumbnail: UIImage?
    }

    var pages: [Page] = []
    var dropped = 0
    var loading = true
    var failed: String?
    let ledgers: [ShareInbox.Ledger]
    var ledgerId: String?
    var note = ""

    init() {
        let saved = ShareInbox.readLedgers()
        ledgers = saved?.ledgers ?? []
        ledgerId = saved?.defaultId
    }

    var ledger: ShareInbox.Ledger? { ledgers.first { $0.id == ledgerId } }

    func load(_ items: [NSExtensionItem]) async {
        let providers = items.flatMap { $0.attachments ?? [] }.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        dropped = max(0, providers.count - ShareInbox.pageLimit)
        for provider in providers.prefix(ShareInbox.pageLimit) {
            guard let data = await Self.imageData(provider) else { continue }
            pages.append(Page(data: data, thumbnail: Self.thumbnail(data)))
        }
        loading = false
    }

    func save() throws -> UUID {
        guard let inbox = ShareInbox.inbox else { throw CocoaError(.fileWriteNoPermission) }
        let id = UUID()
        let directory = inbox.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let names = pages.indices.map { "page-\($0 + 1)" }
        for (page, name) in zip(pages, names) {
            try page.data.write(to: directory.appending(path: name))
        }
        let item = ShareInbox.Item(ledgerId: ledger?.id, note: note.trimmingCharacters(in: .whitespacesAndNewlines), pages: names, createdAt: Date())
        try JSONEncoder().encode(item).write(to: directory.appending(path: ShareInbox.itemFile), options: .atomic)
        return id
    }

    private static func imageData(_ provider: NSItemProvider) async -> Data? {
        if let data = await withCheckedContinuation({ (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in continuation.resume(returning: data) }
        }) { return data }
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadObject(ofClass: UIImage.self) { image, _ in continuation.resume(returning: (image as? UIImage)?.pngData()) }
        }
    }

    private static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 600,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map(UIImage.init(cgImage:))
    }
}
