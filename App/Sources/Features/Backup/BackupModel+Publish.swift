import AppDiagnostics
import Foundation
import LedgerPersistence
import UIKit

extension BackupModel {
    func libraryPath(container: URL, account: String?, install: BackupInstall) -> (url: URL, relative: String) {
        let url = BackupLibrary.directory(documents: container.appendingPathComponent("Documents"), accountId: account, deviceId: install.deviceId)
        return (url, String(url.path.dropFirst(container.path.count + 1)))
    }

    func backUp() {
        guard !AppServices.needsDataRecovery else { return }
        guard pending == nil else { refresh(); return }
        run {
            try self.authorize()
            guard let identity = Self.identity(), let container = self.container, let install = self.install else { throw BackupCloudError.signedOut }
            let account = self.account
            let store = AppServices.store, name = UIDevice.current.name, publishStore = self.publishStore
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
            let staging = try self.workDirectory()
            defer { try? FileManager.default.removeItem(at: staging) }
            self.phase = String(localized: "Creating backup…")
            let (encoded, browse) = try await self.background {
                let package = staging.appendingPathComponent("package")
                let manifest = try store.makeBackup(at: package, deviceId: install.deviceId, deviceName: name, appVersion: version, accountId: account)
                let encoded = try BackupFiles.encode(package: package, into: staging.appendingPathComponent("encoded"))
                let browse = try? BackupBrowse.write(package: package, manifest: manifest, to: try publishStore.clearedBrowseDirectory())
                return (encoded, browse)
            }
            try Task.checkCancellation()
            try self.authorize(identity: identity, account: account)
            let library = self.libraryPath(container: container, account: account, install: install)
            let referenced = Set(encoded.snapshot.segments.map(\.path) + encoded.snapshot.media.map(\.path))
            var pending = BackupPending(library: library.relative, snapshotId: encoded.snapshot.id, snapshotPath: nil, protected: referenced,
                                        awaiting: referenced, identity: identity, account: account, dataset: store.writer.path,
                                        revision: encoded.snapshot.revision, summary: BackupSummary(encoded.snapshot), browse: browse)
            self.phase = String(localized: "Uploading backup")
            try await BackupLock.shared.withLock {
                let unstaged = pending
                try await self.background {
                    try publishStore.save(encoded.snapshot)
                    try publishStore.save(unstaged)
                }
                self.pending = pending
                do {
                    let written = Set(try await self.background {
                        guard Self.identity() == identity else { throw BackupCloudError.iCloudChanged }
                        let known = try publishStore.known(library: library.relative, identity: identity)
                        return try BackupCloudFiles.coordinated(library.url, writing: true) { try BackupLibrary(root: $0).stage(encoded, known: known) }
                    })
                    let sizes = encoded.snapshot.segments.map { ($0.path, $0.size) } + encoded.snapshot.media.map { ($0.path, $0.size) }
                    pending.summary?.addedBytes = sizes.filter { written.contains($0.0) }.reduce(0) { $0 + $1.1 }
                    pending.uploading = written.count
                } catch {
                    self.abandonPending()
                    throw error
                }
                pending.staged = true
                let staged = pending
                try await self.background { try publishStore.save(staged) }
                self.pending = pending
            }
        }
        refresh()
    }

    // Files first, snapshot last: a snapshot only appears once everything it names has finished uploading.
    func confirmPublish() async {
        await BackupLock.shared.withLock { await confirmPublishLocked() }
    }

    private func confirmPublishLocked() async {
        guard var pending, let container else { return }
        guard pending.identity == Self.identity(), pending.account == account else {
            abandonPending()
            message = BackupCloudError.accountChanged.localizedDescription
            return
        }
        let root = container.appendingPathComponent(pending.library)
        let publishStore = self.publishStore
        do {
            let awaiting = pending.awaiting
            let remaining = try await background { try BackupCloudFiles.notUploaded(root, paths: awaiting) }
            if !remaining.isEmpty {
                if remaining != pending.awaiting {
                    pending.awaiting = remaining
                    let saved = pending
                    try await background { try publishStore.save(saved) }
                    self.pending = pending
                }
                phase = String(localized: "Waiting for iCloud upload…")
                let total = Double(max(pending.uploading ?? pending.protected.count, remaining.count, 1))
                progress = pending.snapshotPath == nil ? 1 - Double(remaining.count) / total : nil
                return
            }
            if pending.snapshotPath == nil {
                let id = pending.snapshotId
                let path = try await background {
                    guard let snapshot = try publishStore.pendingSnapshot(), snapshot.id == id else { throw BackupError.invalid(.notPending) }
                    return try BackupCloudFiles.coordinated(root, writing: true) { try BackupLibrary(root: $0).publish(snapshot) }
                }
                pending.snapshotPath = path
                pending.awaiting = [path]
                let saved = pending
                try await background { try publishStore.save(saved) }
                self.pending = pending
                return
            }
            let finished = pending
            try await background { try publishStore.addKnown(finished.protected, library: finished.library, identity: finished.identity) }
            saved.success = pending.summary
            saved.successDataset = pending.dataset
            saved.browseStale = await publishBrowse(pending, root: root) ? nil : true
            persist()
            try await background { try publishStore.clear() }
            self.pending = nil
            phase = nil
            progress = nil
            message = nil
            await retainLatestLocked()
            checkAutomatic()
        } catch BackupCloudError.missing {
            // A file this publish staged is gone (deleted in Files, or another account's data was removed), so the
            // snapshot could never be restored. Start over with a new backup instead of waiting forever.
            abandonPending()
            message = BackupCloudError.missing.localizedDescription
            checkAutomatic()
        } catch {
            await NetworkDiagnostics.shared.record(.init("icloud.upload"), phase: "failed", error: error)
            message = NetworkFailure.message(error)
        }
    }

    private func publishBrowse(_ pending: BackupPending, root: URL) async -> Bool {
        guard let browse = pending.browse else { return false }
        let local = publishStore.browseDirectory
        do {
            try await background {
                try BackupCloudFiles.coordinated(root, writing: true) { try BackupLibrary(root: $0).updateBrowse(from: local, result: browse) }
            }
            return browse.failed.isEmpty
        } catch {
            await NetworkDiagnostics.shared.record(.init("icloud.browse"), phase: "failed", error: error)
            return false
        }
    }

    func retainLatest() async {
        await BackupLock.shared.withLock { await retainLatestLocked() }
    }

    private func retainLatestLocked() async {
        guard let container, let install, let identity = saved.identity, identity == Self.identity() else { return }
        let library = libraryPath(container: container, account: account, install: install)
        let publishStore = self.publishStore
        do {
            let removed = try await background {
                let protected = (try publishStore.pending()?.protected ?? []).union(try publishStore.migrationProtected())
                let paths = try BackupLibrary(root: library.url).snapshotPaths()
                try await BackupCloudFiles.download(paths.map { library.url.appendingPathComponent($0) }) { _ in }
                let result = try BackupCloudFiles.coordinated(library.url, writing: true) { root in
                    let library = BackupLibrary(root: root)
                    return (try library.retain(keep: 7, protected: protected), try library.usage())
                }
                try publishStore.removeKnown(result.0, library: library.relative, identity: identity)
                return result
            }
            saved.libraryBytes = removed.1
            persist()
            let gone = Set(removed.0.map { library.url.appendingPathComponent($0).standardizedFileURL })
            items.removeAll { gone.contains($0.url.standardizedFileURL) }
        } catch {
            await NetworkDiagnostics.shared.record(.init("icloud.retain"), phase: "failed", error: error)
            message = NetworkFailure.message(error)
        }
    }

    var migrationEnvironment: LegacyBackupMigration.Environment? {
        guard let container, let install, let identity = Self.identity(), identity == saved.identity else { return nil }
        return .init(documents: container.appendingPathComponent("Documents"), identity: identity, install: install)
    }

    func convert(device: UUID) {
        do { try publishStore.requestConversion(of: device) } catch {
            message = NetworkFailure.message(error)
            return
        }
        AppMigrationCoordinator.shared.resume()
    }
}
