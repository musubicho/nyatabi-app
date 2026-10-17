import Foundation
import GRDB
import LedgerDomain

// Reading copies of the latest backup. Restore never reads them, so a failed spreadsheet only leaves an older copy in place.
public enum BackupBrowse {
    public struct Result: Codable, Sendable, Equatable {
        public var ledgers: [String]
        public var failed: [String]
    }

    static let sheet = "Ledger.xlsx"
    static let note = "README.txt"

    // Reads the database captured in the package, so the spreadsheets match the snapshot made from it.
    public static func write(package: URL, manifest: BackupManifest, to directory: URL) throws -> Result {
        let store = try LedgerStore.onDisk(at: package.appendingPathComponent("ledger.sqlite"), actorId: EntityID())
        defer { try? store.close() }
        let ledgers = try store.writer.read { try Ledger.filter(Column("deletedAt") == nil).order(Column("id")).fetchAll($0) }
        var result = Result(ledgers: [], failed: [])
        for ledger in ledgers {
            let id = ledger.id.description
            let folder = directory.appendingPathComponent(id, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try store.exportXLSX(ledgerId: ledger.id, to: folder.appendingPathComponent(sheet))
                try Data(text(ledger: ledger.name, manifest: manifest).utf8).write(to: folder.appendingPathComponent(note), options: .atomic)
                result.ledgers.append(id)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: folder)
                result.failed.append(id)
            }
        }
        return result
    }

    private static func text(ledger: String, manifest: BackupManifest) -> String {
        let date = manifest.createdAt.formatted(date: .long, time: .shortened)
        return String(localized: """
        \(ledger)

        Ledger.xlsx shows this ledger as it was in the backup made on \(date) (backup \(manifest.id.uuidString)). It is a copy for reading and is replaced after a later backup when the ledger changes. Editing it doesn't change Nyatabi or your backups.

        The Records and Media folders hold the data Nyatabi restores from. They aren't meant to be read directly.
        """, bundle: .module)
    }
}

extension BackupLibrary {
    public func updateBrowse(from local: URL, result: BackupBrowse.Result) throws {
        let manager = FileManager.default
        let browse = root.appendingPathComponent("Browse", isDirectory: true)
        try manager.createDirectory(at: browse, withIntermediateDirectories: true)
        for ledger in result.ledgers {
            let source = local.appendingPathComponent(ledger), target = browse.appendingPathComponent(ledger)
            let sheet = try Data(contentsOf: source.appendingPathComponent(BackupBrowse.sheet))
            if (try? Data(contentsOf: target.appendingPathComponent(BackupBrowse.sheet))) == sheet { continue }
            try manager.createDirectory(at: target, withIntermediateDirectories: true)
            try sheet.write(to: target.appendingPathComponent(BackupBrowse.sheet), options: .atomic)
            try Data(contentsOf: source.appendingPathComponent(BackupBrowse.note)).write(to: target.appendingPathComponent(BackupBrowse.note), options: .atomic)
        }
        let keep = Set(result.ledgers + result.failed)
        for name in try manager.contentsOfDirectory(atPath: browse.path) where !name.hasPrefix(".") && !keep.contains(name) {
            try manager.removeItem(at: browse.appendingPathComponent(name))
        }
    }
}
