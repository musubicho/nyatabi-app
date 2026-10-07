import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

enum ShareImport {
    struct Imported {
        var ledger: Ledger
        var receiptId: EntityID
        var note: String
    }

    enum ImportError: Error { case unreadablePage(String) }

    @MainActor
    static func run(in navigation: UINavigationController?) {
        guard let navigation, let home = navigation.viewControllers.first as? HomeViewController else { return }
        var opened: Imported?
        for directory in pending() {
            if let imported = try? importItem(at: directory, store: AppServices.store, fallback: home.target?.ledger) { opened = imported }
        }
        guard let opened else { return }
        navigation.presentedViewController?.dismiss(animated: false)
        home.openSharedReceipt(opened)
    }

    static func pending(in inbox: URL? = ShareInbox.inbox) -> [URL] {
        guard let inbox, let directories = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.creationDateKey]) else { return [] }
        let created = { (url: URL) in (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return directories
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: ShareInbox.itemFile).path) }
            .sorted { created($0) < created($1) }
    }

    @MainActor
    static func importItem(at directory: URL, store: LedgerStore, fallback: Ledger?) throws -> Imported? {
        let item = try JSONDecoder().decode(ShareInbox.Item.self, from: Data(contentsOf: directory.appending(path: ShareInbox.itemFile)))
        guard let ledger = try item.ledgerId.flatMap(EntityID.init).flatMap({ try writableLedger($0, store: store) }) ?? fallback else { return nil }
        let pages = try item.pages.map { name in
            let data = try Data(contentsOf: directory.appending(path: name))
            guard let image = UIImage(data: data) else { throw ImportError.unreadablePage(name) }
            return (image: image, original: Optional(data))
        }
        let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: LedgerViewController.receiptPages(pages, capturedAt: item.createdAt))
        try? FileManager.default.removeItem(at: directory)
        return Imported(ledger: ledger, receiptId: receipt.id, note: item.note)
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
