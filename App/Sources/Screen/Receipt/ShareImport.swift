import AppDiagnostics
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

struct SharePage: Equatable, Sendable {
    var title: String
    var type: String
    var text: String
}

@MainActor
protocol ShareResolving {
    func place(from url: URL, ledger: Ledger) async throws -> Candidate
    func page(at url: URL) async -> SharePage?
    func intent(of page: SharePage, url: URL, note: String, ledger: Ledger) async -> SharedSource.Hint?
    func geocode(_ name: String, near ledger: Ledger) async -> Candidate?
}

enum ShareImport {
    enum Landing: Equatable {
        case receipt(EntityID, note: String)
        case chat(text: String, places: [Candidate], sources: [SharedSource], files: [AgentFile] = [])
        case idea(EntityID, silent: Bool)
    }

    struct Imported {
        var ledger: Ledger
        var landing: Landing
        var directory: URL
    }

    enum ImportError: Error, CustomNSError {
        case unreadablePage(String), unreadableDocument
        static var errorDomain: String { "Nyatabi.ShareImportError" }
        var errorCode: Int { if case .unreadablePage = self { 1 } else { 2 } }
    }

    @MainActor private static var running = false
    @MainActor private static var unsent: Set<String> = []

    @MainActor
    static func run(in navigation: UINavigationController?) {
        guard !running, let navigation, let home = navigation.rootHome, (!pending().isEmpty || !SharedReceiptInbox.pending().isEmpty) else { return }
        running = true
        Task { @MainActor in
            defer { running = false }
            for directory in SharedReceiptInbox.pending() {
                do {
                    let (receipt, _) = try SharedReceiptInbox.read(directory)
                    guard await LedgerAccess.shared.require([receipt.ledgerId]) else { continue }
                    try importConfirmed(at: directory, store: AppServices.store)
                } catch {
                    await NetworkDiagnostics.shared.record(.init("share.import.confirmed"), phase: "failed", error: error)
                    Toast.show(String(localized: "A shared receipt couldn't be added. It is kept safely for the next attempt.") + " " + error.localizedDescription)
                }
            }
            var screen: LedgerViewController?
            var reading: Task<Void, any Error>?
            let imported = await importNext(in: ShareInbox.inbox, store: AppServices.store, fallback: home.target?.ledger, resolver: LiveShareResolver(),
                                            skipping: unsent, authorize: { await LedgerAccess.shared.require([$0.id]) }) { ledger in
                navigation.presentedViewController?.dismiss(animated: false)
                let ledgerScreen = LedgerViewController(ledger: ledger)
                navigation.setViewControllers([home, ledgerScreen], animated: true)
                UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
                screen = ledgerScreen
                reading?.cancel()
                reading = Task {
                    try await Task.sleep(for: .milliseconds(600))
                    Toast.show(String(localized: "Reading what you shared…"))
                }
            }
            reading?.cancel()
            guard let imported, let screen, navigation.isShowing(screen), navigation.presentedViewController == nil else { return }
            if home.openShared(imported, from: screen) { finish(imported) } else { unsent.insert(imported.directory.lastPathComponent) }
        }
    }

    @MainActor
    static func importConfirmed(at directory: URL, store: LedgerStore) throws {
        let (confirmed, originals) = try SharedReceiptInbox.read(directory)
        let pages = try originals.map { data -> (image: UIImage, original: Data?) in
            guard let image = UIImage(data: data) else { throw ImportError.unreadablePage(directory.lastPathComponent) }
            return (image, data)
        }
        try store.importConfirmedReceipt(confirmed, pages: LedgerViewController.receiptPages(pages, capturedAt: confirmed.readAt))
        try FileManager.default.removeItem(at: directory)
    }

    static func finish(_ imported: Imported) {
        try? FileManager.default.removeItem(at: imported.directory)
    }

    @MainActor
    static func importNext(in inbox: URL?, store: LedgerStore, fallback: Ledger?, resolver: some ShareResolving, skipping: Set<String> = [],
                           authorize: (Ledger) async -> Bool = { _ in true },
                           willLand: (Ledger) -> Void) async -> Imported? {
        for directory in pending(in: inbox) where !skipping.contains(directory.lastPathComponent) {
            let item: ShareInbox.Item, found: Ledger?
            do {
                item = try read(directory)
                found = try self.ledger(for: item, store: store, fallback: fallback)
            } catch {
                await NetworkDiagnostics.shared.record(.init("share.import.read"), phase: "failed", error: error)
                continue
            }
            guard let ledger = found else { continue }
            guard await authorize(ledger) else { return nil }
            let quiet = isQuiet(item, ledger: ledger)
            if !quiet { willLand(ledger) }
            do {
                guard let imported = try await importItem(directory, item: item, ledger: ledger, store: store, resolver: resolver), !quiet else { continue }
                return imported
            } catch let error as ImportError {
                await NetworkDiagnostics.shared.record(.init("share.import"), phase: "failed", error: error)
                try? FileManager.default.removeItem(at: directory)
                Toast.show(String(localized: "Couldn't read what you shared"))
            } catch {
                await NetworkDiagnostics.shared.record(.init("share.import"), phase: "failed", error: error)
                continue
            }
        }
        return nil
    }

    static func pending(in inbox: URL? = ShareInbox.inbox) -> [URL] {
        guard let inbox, let directories = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.creationDateKey]) else { return [] }
        let created = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return directories
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: ShareInbox.itemFile).path) }
            .sorted { created($0) < created($1) }
    }

    @MainActor
    static func importItem(at directory: URL, store: LedgerStore, fallback: Ledger?, resolver: some ShareResolving) async throws -> Imported? {
        let item = try read(directory)
        guard let ledger = try ledger(for: item, store: store, fallback: fallback) else { return nil }
        return try await importItem(directory, item: item, ledger: ledger, store: store, resolver: resolver)
    }

    @MainActor
    private static func importItem(_ directory: URL, item: ShareInbox.Item, ledger: Ledger, store: LedgerStore, resolver: some ShareResolving) async throws -> Imported? {
        guard let landing = try await land(item, in: directory, ledger: ledger, store: store, resolver: resolver) else { return nil }
        if case .chat = landing {} else { try? FileManager.default.removeItem(at: directory) }
        return Imported(ledger: ledger, landing: landing, directory: directory)
    }

    private static func read(_ directory: URL) throws -> ShareInbox.Item {
        try JSONDecoder().decode(ShareInbox.Item.self, from: Data(contentsOf: directory.appending(path: ShareInbox.itemFile)))
    }

    private static func ledger(for item: ShareInbox.Item, store: LedgerStore, fallback: Ledger?) throws -> Ledger? {
        try item.ledgerId.flatMap(EntityID.init).flatMap { try writableLedger($0, store: store) } ?? fallback
    }

    private static func isQuiet(_ item: ShareInbox.Item, ledger: Ledger) -> Bool {
        guard ledger.isTrip, case .link(let raw, _) = item.content, let url = URL(string: raw) else { return false }
        return ShareInbox.mapProvider(url) != nil
    }

    private static func source(_ kind: SharedSource.Kind, title: String, url: String?, excerpt: String = "", hint: SharedSource.Hint?) -> SharedSource {
        SharedSource(kind: kind, title: String(title.prefix(512)), url: url.flatMap { $0.count <= 4096 ? $0 : nil },
                     excerpt: String(excerpt.prefix(SharedSource.excerptLimit)), hint: hint)
    }

    @MainActor
    private static func land(_ item: ShareInbox.Item, in directory: URL, ledger: Ledger, store: LedgerStore, resolver: some ShareResolving) async throws -> Landing? {
        let note = item.note
        func chat(places: [Candidate] = [], sources: [SharedSource] = []) -> Landing {
            .chat(text: note.isEmpty ? String(localized: "Take a look at this") : note, places: places, sources: sources)
        }
        switch item.content {
        case .pages(let names):
            let pages = try names.map { name in
                let data = try Data(contentsOf: directory.appending(path: name))
                guard let image = UIImage(data: data) else { throw ImportError.unreadablePage(name) }
                return (image: image, original: Optional(data))
            }
            return try receipt(pages, item: item, ledger: ledger, store: store)
        case .pdf(let file, let name):
            switch try await SharePDF.read(directory.appending(path: file)) {
            case .text(let text):
                return chat(sources: [source(.document, title: name, url: nil, excerpt: text, hint: nil)])
            case .pages(let images):
                return try receipt(images.map { (image: $0, original: nil) }, item: item, ledger: ledger, store: store)
            }
        case .table(let file, let name):
            guard let kind = TableFileKind(filename: name) ?? TableFileKind(filename: file) else { throw ImportError.unreadableDocument }
            let table = AgentFile(name: name, kind: kind, data: try Data(contentsOf: directory.appending(path: file)))
            return .chat(text: note.isEmpty ? String(localized: "Import this file") : note, places: [], sources: [], files: [table])
        case .text(let text):
            return .chat(text: [note, String(text.prefix(ShareInbox.textLimit))].filter { !$0.isEmpty }.joined(separator: "\n"), places: [], sources: [])
        case .link(let raw, let title):
            guard let url = URL(string: raw) else { return chat() }
            if ShareInbox.mapProvider(url) != nil {
                guard let place = try? await resolver.place(from: url, ledger: ledger) else {
                    return ledger.isTrip ? nil : chat(sources: [source(.link, title: title ?? url.host() ?? raw, url: raw, hint: .place)])
                }
                guard ledger.isTrip else { return chat(places: [place]) }
                return .idea(try idea(place, note: note, ledger: ledger, store: store), silent: true)
            }
            guard let page = await resolver.page(at: url) else {
                return chat(sources: [source(.link, title: title ?? url.host() ?? raw, url: raw, hint: nil)])
            }
            let hint = await resolver.intent(of: page, url: url, note: note, ledger: ledger)
            if hint == .place, ledger.isTrip, let place = await resolver.geocode(page.title, near: ledger) {
                return .idea(try idea(place, note: note, ledger: ledger, store: store), silent: false)
            }
            return chat(sources: [source(.link, title: page.title.isEmpty ? title ?? url.host() ?? raw : page.title, url: raw, excerpt: page.text, hint: hint)])
        }
    }

    @MainActor
    private static func receipt(_ pages: [(image: UIImage, original: Data?)], item: ShareInbox.Item, ledger: Ledger, store: LedgerStore) throws -> Landing {
        let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: LedgerViewController.receiptPages(Array(pages.prefix(ShareInbox.pageLimit)), capturedAt: item.createdAt))
        return .receipt(receipt.id, note: item.note)
    }

    private static func idea(_ place: Candidate, note: String, ledger: Ledger, store: LedgerStore) throws -> EntityID {
        let draft = PlanDraft(ledgerId: ledger.id, kind: .sight, title: place.name, note: note.isEmpty ? nil : note)
        return try store.savePlan(id: nil, draft, place: place, endPlace: nil).id
    }

    private static func writableLedger(_ id: EntityID, store: LedgerStore) throws -> Ledger? {
        try store.writer.read { db in
            guard let ledger = try Ledger.fetchOne(db, key: id.description), ledger.deletedAt == nil, ledger.archivedAt == nil,
                  try !LedgerStore.isLedgerReadOnly(db, ledgerId: id) else { return nil }
            return ledger
        }
    }

    static func writeLedgers(_ ledgers: [Ledger], defaultId: EntityID?, now: Date = Date()) {
        guard let file = ShareInbox.ledgersFile else { return }
        let snapshot = ShareInbox.Ledgers(ledgers: ledgers.map { ledger in
            ShareInbox.Ledger(id: ledger.id.description, name: ledger.name, isTrip: ledger.isTrip, detail: detail(ledger, now: now))
        }, defaultId: defaultId?.description)
        guard let data = try? JSONEncoder().encode(snapshot), data != (try? Data(contentsOf: file)) else { return }
        try? data.write(to: file, options: .atomic)
    }

    private static func detail(_ ledger: Ledger, now: Date) -> String? {
        switch TripStage(ledger: ledger, now: now) {
        case .upcoming(let days): days == 1 ? String(localized: "Leaving tomorrow") : String(localized: "Before the trip · \(days) days to go")
        case .inProgress(let day, let count): "\(TripDayText.day(day)) · \(TripDayText.length(count))"
        case .finished, nil: nil
        }
    }
}
