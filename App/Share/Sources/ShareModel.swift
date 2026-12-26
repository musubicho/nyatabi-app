import ImageIO
import Observation
import PDFKit
import UIKit
import UniformTypeIdentifiers

@MainActor @Observable
final class ShareModel {
    struct Page: Identifiable {
        let id = UUID()
        let data: Data
        let thumbnail: UIImage?
    }

    struct Document {
        let data: Data
        let name: String
        let pageCount: Int
        let thumbnail: UIImage?
    }

    struct Link {
        let url: URL
        let title: String?
        let text: String?

        var mapProvider: ShareInbox.MapProvider? { ShareInbox.mapProvider(url) }
        var place: ShareInbox.PlacePreview { ShareInbox.placePreview(url: url, text: text) }
        var placeName: String {
            place.name ?? (mapProvider == .apple ? String(localized: "Apple Maps place") : String(localized: "Google Maps place"))
        }
    }

    struct Table {
        let data: Data
        let name: String
    }

    enum Content {
        case pages([Page])
        case pdf(Document)
        case table(Table)
        case link(Link)
        case text(String)
    }

    var content: Content?
    var dropped = 0
    var loading = true
    var failed: String?
    var saved: UUID?
    let ledgers: [ShareInbox.Ledger]
    var ledgerId: String?
    var note = ""

    init() {
        let saved = ShareInbox.readLedgers()
        ledgers = saved?.ledgers ?? []
        ledgerId = saved?.defaultId
    }

    var ledger: ShareInbox.Ledger? { ledgers.first { $0.id == ledgerId } }

    var pages: [Page] {
        if case .pages(let pages) = content { pages } else { [] }
    }

    var placeLink: Link? {
        if case .link(let link) = content, link.mapProvider != nil { link } else { nil }
    }

    var addsIdeaQuietly: Bool { placeLink != nil && ledger?.isTrip == true }

    func load(_ items: [NSExtensionItem]) async {
        defer { loading = false }
        let providers = items.flatMap { $0.attachments ?? [] }
        let caption = items.lazy.compactMap { $0.attributedContentText?.string ?? $0.attributedTitle?.string }.first { !$0.isEmpty }
        switch ShareInbox.kind(of: providers.map(\.registeredTypeIdentifiers)) {
        case .pages:
            let images = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
            dropped = max(0, images.count - ShareInbox.pageLimit)
            var pages: [Page] = []
            for provider in images.prefix(ShareInbox.pageLimit) {
                guard let data = await Self.imageData(provider) else { continue }
                pages.append(Page(data: data, thumbnail: Self.thumbnail(data)))
            }
            content = pages.isEmpty ? nil : .pages(pages)
        case .pdf:
            guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }),
                  let data = await Self.data(provider, type: .pdf), let document = PDFDocument(data: data) else { return }
            let name = provider.suggestedName.map { $0.hasSuffix(".pdf") ? $0 : "\($0).pdf" } ?? "Document.pdf"
            let thumbnail = document.page(at: 0)?.thumbnail(of: CGSize(width: 280, height: 400), for: .mediaBox)
            content = .pdf(Document(data: data, name: name, pageCount: document.pageCount, thumbnail: thumbnail))
        case .table:
            guard let (provider, type) = providers.lazy.compactMap({ provider in
                ShareInbox.tableTypes.first { provider.hasItemConformingToTypeIdentifier($0.identifier) }.map { (provider, $0) }
            }).first, let data = await Self.data(provider, type: type) else { return }
            let ext = type.preferredFilenameExtension ?? "csv"
            let name = provider.suggestedName.map { ($0 as NSString).pathExtension.isEmpty ? "\($0).\(ext)" : $0 } ?? "Table.\(ext)"
            content = .table(Table(data: data, name: name))
        case .link:
            guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }),
                  let url = await Self.url(provider), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
            var text = caption
            if text == nil, let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }) {
                text = await Self.text(provider)
            }
            let title = text?.split(whereSeparator: \.isNewline).first.map(String.init).flatMap { URL(string: $0)?.scheme == nil ? $0 : nil }
            content = .link(Link(url: url, title: title, text: text))
        case .text:
            guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }),
                  let text = await Self.text(provider), !text.isEmpty else { return }
            content = .text(text)
        case nil:
            return
        }
    }

    func save() throws -> UUID {
        guard let inbox = ShareInbox.inbox, let content else { throw CocoaError(.fileWriteNoPermission) }
        let id = UUID()
        let directory = inbox.appending(path: id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stored: ShareInbox.Content
        switch content {
        case .pages(let pages):
            let names = pages.indices.map { "page-\($0 + 1)" }
            for (page, name) in zip(pages, names) { try page.data.write(to: directory.appending(path: name)) }
            stored = .pages(names)
        case .pdf(let document):
            try document.data.write(to: directory.appending(path: "document.pdf"))
            stored = .pdf(file: "document.pdf", name: document.name)
        case .table(let table):
            let file = "table." + ((table.name as NSString).pathExtension.isEmpty ? "csv" : (table.name as NSString).pathExtension.lowercased())
            try table.data.write(to: directory.appending(path: file))
            stored = .table(file: file, name: table.name)
        case .link(let link):
            stored = .link(url: link.url.absoluteString, title: link.place.name ?? link.title)
        case .text(let text):
            stored = .text(String(text.prefix(ShareInbox.textLimit)))
        }
        let item = ShareInbox.Item(ledgerId: ledger?.id, note: note.trimmingCharacters(in: .whitespacesAndNewlines), content: stored, createdAt: Date())
        try JSONEncoder().encode(item).write(to: directory.appending(path: ShareInbox.itemFile), options: .atomic)
        return id
    }

    func discard(_ id: UUID) {
        guard let directory = ShareInbox.inbox?.appending(path: id.uuidString, directoryHint: .isDirectory) else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    private static func data(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in continuation.resume(returning: data) }
        }
    }

    private static func url(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func text(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text?.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    private static func imageData(_ provider: NSItemProvider) async -> Data? {
        // Some hosts vend an archived UIImage as public.image, which ImageIO accepts as a source with no frames.
        if let data = await data(provider, type: .image), let source = CGImageSourceCreateWithData(data as CFData, nil),
           CGImageSourceGetCount(source) > 0 { return data }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
                if let image = item as? UIImage { continuation.resume(returning: image.pngData()) }
                else if let url = item as? URL { continuation.resume(returning: try? Data(contentsOf: url)) }
                else { continuation.resume(returning: nil) }
            }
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
