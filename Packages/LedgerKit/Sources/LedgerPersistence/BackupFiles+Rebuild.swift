import Foundation
import GRDB

extension BackupFiles {
    // Rebuilds the package that makeBackup would have written, so restore goes through BackupArchive.prepareRestore unchanged.
    public static func rebuild(_ snapshot: FileSnapshot, from root: URL, to package: URL) throws -> BackupManifest {
        guard snapshot.format == format, snapshot.version == 1 else { throw BackupError.unsupported }
        let migrator = Migrations.migrator(attachmentDirectory: package.appendingPathComponent("Attachments"),
                                           receiptDirectory: package.appendingPathComponent("Receipts"),
                                           blobDirectory: package.appendingPathComponent("Blobs"))
        let known = migrator.migrations
        guard Set(snapshot.migrations).isSubset(of: known) else { throw BackupError.unsupported }
        guard let last = snapshot.migrations.max(by: { known.firstIndex(of: $0) ?? 0 < known.firstIndex(of: $1) ?? 0 }),
              Set(known.prefix(through: known.firstIndex(of: last) ?? 0)) == Set(snapshot.migrations) else { throw BackupError.invalid(.migrations) }
        for segment in snapshot.segments {
            guard allowed(segment.path, prefix: "Records/") else { throw BackupError.invalid(.packagePath) }
            try verify(root.appendingPathComponent(segment.path), size: segment.size, sha256: segment.sha256)
        }
        let media = Dictionary(snapshot.media.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for item in snapshot.media {
            guard allowed(item.path, prefix: "Media/") else { throw BackupError.invalid(.packagePath) }
            try verify(root.appendingPathComponent(item.path), size: item.size, sha256: item.sha256)
        }
        guard snapshot.placements.allSatisfy({ media[$0.media] != nil && BackupArchive.allowedPath($0.path) && $0.path != "ledger.sqlite" }) else {
            throw BackupError.invalid(.manifestFiles)
        }

        let manager = FileManager.default
        guard !manager.fileExists(atPath: package.path) else { throw BackupError.invalid(.destinationExists) }
        try manager.createDirectory(at: package, withIntermediateDirectories: true)
        do {
            let database = package.appendingPathComponent("ledger.sqlite")
            let queue = try DatabaseQueue(path: database.path)
            do {
                try migrator.migrate(queue, upTo: last)
                try queue.writeWithoutTransaction { db in
                    try db.execute(sql: "PRAGMA foreign_keys = OFF")
                    try db.inTransaction {
                        try insert(snapshot, from: root, into: db)
                        return .commit
                    }
                }
                try queue.close()
            } catch { try? queue.close(); throw error }
            for placement in snapshot.placements {
                let destination = package.appendingPathComponent(placement.path)
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: root.appendingPathComponent(placement.media), to: destination)
            }
            var files = [BackupManifest.File(path: "ledger.sqlite", size: try BackupArchive.size(database), sha256: try BackupArchive.digest(database))]
            files += snapshot.placements.compactMap { placement in
                media[placement.media].map { BackupManifest.File(path: placement.path, size: $0.size, sha256: $0.sha256) }
            }
            let manifest = BackupManifest(id: snapshot.id, createdAt: snapshot.createdAt, appVersion: snapshot.appVersion, deviceId: snapshot.deviceId,
                                          deviceName: snapshot.deviceName, actorId: snapshot.actorId, accountId: snapshot.accountId,
                                          migrations: snapshot.migrations, revision: snapshot.revision, ledgerCount: snapshot.ledgerCount,
                                          expenseCount: snapshot.expenseCount, missingCloudImages: snapshot.missingCloudImages,
                                          omittedFiles: snapshot.omittedFiles, files: files.sorted { $0.path < $1.path })
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: package.appendingPathComponent("manifest.json"), options: .atomic)
            return manifest
        } catch {
            try? manager.removeItem(at: package)
            throw error
        }
    }

    private static func insert(_ snapshot: FileSnapshot, from root: URL, into db: Database) throws {
        let triggers = try Row.fetchAll(db, sql: "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' AND sql IS NOT NULL")
        for trigger in triggers { try db.execute(sql: "DROP TRIGGER \((trigger["name"] as String).quotedDatabaseIdentifier)") }
        let tables = Set(try BackupRows.tables(db))
        for table in tables { try db.execute(sql: "DELETE FROM \(table.quotedDatabaseIdentifier)") }
        if try db.tableExists("sqlite_sequence") { try db.execute(sql: "DELETE FROM sqlite_sequence") }
        for segment in snapshot.segments {
            let body = try JSONDecoder().decode(SegmentBody.self, from: Data(contentsOf: root.appendingPathComponent(segment.path)))
            guard body.format == 1, body.table == segment.table, body.key == segment.key, tables.contains(body.table) else { throw BackupError.unsupported }
            let existing = Set(try db.columns(in: body.table).map(\.name))
            guard body.columns.allSatisfy({ $0 == BackupRows.rowid || existing.contains($0) }) else { throw BackupError.unsupported }
            let names = body.columns.map { $0 == BackupRows.rowid ? "rowid" : $0.quotedDatabaseIdentifier }.joined(separator: ", ")
            let marks = Array(repeating: "?", count: body.columns.count).joined(separator: ", ")
            let statement = try db.makeStatement(sql: "INSERT INTO \(body.table.quotedDatabaseIdentifier) (\(names)) VALUES (\(marks))")
            for row in body.rows {
                guard row.count == body.columns.count else { throw BackupError.invalid(.manifestFile) }
                try statement.execute(arguments: StatementArguments(row.map(\.databaseValue)))
            }
        }
        for trigger in triggers { try db.execute(sql: trigger["sql"]) }
        guard try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == snapshot.migrations.sorted() else {
            throw BackupError.invalid(.migrations)
        }
    }

    private static func allowed(_ path: String, prefix: String) -> Bool {
        guard path.hasPrefix(prefix), !path.hasPrefix("/") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}
