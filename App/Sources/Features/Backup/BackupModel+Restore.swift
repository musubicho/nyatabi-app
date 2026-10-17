import Foundation
import LedgerDomain
import LedgerPersistence

extension BackupModel {
    func prepare(_ item: Item) {
        discardPrepared()
        restoreStep = .download
        restoreFailure = nil
        run(failure: { self.restoreFailure = $0 }) {
            try self.authorize()
            guard let identity = Self.identity() else { throw BackupCloudError.signedOut }
            let account = self.account, actor = AppServices.actorId
            self.phase = String(localized: "Downloading backup…")
            let source = item.url
            let destination = try self.workDirectory()
            let summary: BackupSummary
            do {
                switch item.kind {
                case .snapshot: summary = try await self.prepareSnapshot(at: source, to: destination, account: account, actor: actor)
                case .legacy: summary = try await self.preparePackage(at: source, to: destination, account: account, actor: actor)
                }
                let ledgers = try await self.background { try BackupArchive.ledgers(inPrepared: destination) }
                try Task.checkCancellation()
                try self.authorize(identity: identity, account: account)
                guard account == self.account else { throw BackupCloudError.accountChanged }
                self.prepared = Prepared(url: destination, summary: summary, ledgers: ledgers, identity: identity, account: account)
                self.restoreStep = .ready
            } catch { try? FileManager.default.removeItem(at: destination); throw error }
        }
    }

    // The snapshot is rebuilt into the package layout an old backup used, so both restore through prepareRestore.
    private func prepareSnapshot(at source: URL, to destination: URL, account: String?, actor: EntityID) async throws -> BackupSummary {
        let root = source.deletingLastPathComponent().deletingLastPathComponent()
        let snapshot = try await background {
            try await BackupCloudFiles.download(source)
            return try BackupCloudFiles.coordinated(source) { try BackupLibrary.snapshot(at: $0) }
        }
        if let owner = snapshot.accountId, owner != account { throw BackupError.otherAccount }
        try BackupArchive.requireSpace(at: AppServices.dataRoot, bytes: snapshot.byteCount * 3)
        let files = (snapshot.segments.map(\.path) + snapshot.media.map(\.path)).map { root.appendingPathComponent($0) }
        try await background {
            try await BackupCloudFiles.download(files) { value in await MainActor.run { BackupModel.shared.progress = value } }
        }
        phase = String(localized: "Checking backup…")
        progress = nil
        restoreStep = .check
        let package = try workDirectory()
        defer { try? FileManager.default.removeItem(at: package) }
        _ = try await background {
            _ = try BackupCloudFiles.coordinated(root) { try BackupFiles.rebuild(snapshot, from: $0, to: package) }
            return try BackupArchive.prepareRestore(from: package, to: destination, accountId: account, actorId: actor)
        }
        return BackupSummary(snapshot)
    }

    private func preparePackage(at source: URL, to destination: URL, account: String?, actor: EntityID) async throws -> BackupSummary {
        try await background { try await BackupCloudFiles.download(source) }
        let manifest = try await background { try BackupCloudFiles.coordinated(source) { try BackupArchive.manifest(at: $0) } }
        if let owner = manifest.accountId, owner != account { throw BackupError.otherAccount }
        try BackupArchive.requireSpace(at: AppServices.dataRoot, bytes: manifest.byteCount * 3)
        phase = String(localized: "Checking backup…")
        progress = nil
        restoreStep = .check
        _ = try await background {
            try BackupCloudFiles.coordinated(source) { try BackupArchive.prepareRestore(from: $0, to: destination, accountId: account, actorId: actor) }
        }
        return BackupSummary(manifest)
    }

    func cancel() { if !installing { operation?.cancel() } }

    func discardPrepared() {
        if let prepared { try? FileManager.default.removeItem(at: prepared.url) }
        prepared = nil
    }

    func closeRestore() {
        cancel()
        discardPrepared()
        restoreStep = nil
        restoreFailure = nil
    }

    func restore() {
        guard let prepared else { return }
        run(failure: { self.restoreFailure = $0 }) {
            try self.authorize(identity: prepared.identity, account: prepared.account)
            guard prepared.account == self.account else { throw BackupCloudError.accountChanged }
            AppMigrationCoordinator.shared.suspend()
            self.installing = true
            defer { self.installing = false }
            self.phase = String(localized: "Restoring your data…")
            self.observation?.cancel()
            await self.observation?.value
            self.observation = nil
            defer { self.discardPrepared(); self.restoreStep = nil; Task { await self.start() } }
            let unclear: [EntityID]
            do { unclear = try await AppServices.installBackup(prepared: prepared.url, accountId: prepared.account) }
            catch {
                Toast.show(NetworkFailure.message(error), style: .failure)
                throw error
            }
            RestoreDoneViewController.present(restored: prepared.ledgers.count, unclear: prepared.ledgers.filter { unclear.contains($0.id) })
        }
    }

    // Deleting a snapshot removes only its manifest; files it shared are reclaimed by this device's own retention pass.
    func delete(_ item: Item) {
        guard item.kind == .snapshot else { return }
        run {
            let identity = Self.identity()
            let url = item.url
            guard identity == self.saved.identity, self.available else { throw BackupCloudError.unavailable }
            try await BackupLock.shared.withLock {
                do {
                    try await self.background { try BackupCloudFiles.coordinated(url, deleting: true) { try FileManager.default.removeItem(at: $0) } }
                } catch CocoaError.fileNoSuchFile {} // A user may already have removed it in Files.
            }
            self.items.removeAll { $0.url == url }
        }
    }
}
