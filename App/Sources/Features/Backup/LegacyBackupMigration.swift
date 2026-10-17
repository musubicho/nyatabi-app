import CryptoKit
import Foundation
import LedgerPersistence

protocol BackupCloudAccess: Sendable {
    func download(_ urls: [URL]) async throws
    func notUploaded(_ root: URL, paths: Set<String>) throws -> Set<String>
    func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T
    func write<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T
    func delete(_ url: URL) throws
}

struct ICloudAccess: BackupCloudAccess {
    func download(_ urls: [URL]) async throws { try await BackupCloudFiles.download(urls) { _ in } }
    func notUploaded(_ root: URL, paths: Set<String>) throws -> Set<String> { try BackupCloudFiles.notUploaded(root, paths: paths) }
    func read<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T { try BackupCloudFiles.coordinated(url, body: body) }
    func write<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T { try BackupCloudFiles.coordinated(url, writing: true, body: body) }
    func delete(_ url: URL) throws { try BackupCloudFiles.coordinated(url, deleting: true) { try FileManager.default.removeItem(at: $0) } }
}

// Codes reach exported diagnostics; never renumber.
enum LegacyBackupError: LocalizedError, CustomNSError {
    case damaged(Int)
    static var errorDomain: String { "Nyatabi.LegacyBackupError" }
    var errorCode: Int { 1 }
    var errorDescription: String? {
        switch self {
        case .damaged(let count): String(localized: "\(count) old backups are damaged and could not be updated. They are kept as they are.")
        }
    }
}

// Converts one old package per step. Each step is safe to repeat: conversion is deterministic, publishing the same
// snapshot again is a no-op, and a source package is deleted only after its replacement is uploaded and it is unchanged.
struct LegacyBackupMigration: AppMigration {
    static let live = LegacyBackupMigration(environment: { await MainActor.run { BackupModel.shared.migrationEnvironment } }, cloud: ICloudAccess(),
                                            store: .shared, work: AppServices.dataRoot.appendingPathComponent("BackupWork/Migration", isDirectory: true))

    struct Environment: Sendable {
        var documents: URL
        var identity: String
        var install: BackupInstall
    }
    private struct Checkpoint: Codable {
        var identity: String?
        var converted: [String: String] = [:]
        var staged: [String: String] = [:]
        var damaged: Set<String> = []
        var missing: [String: Int] = [:]
        var reported = false
    }

    let id = "icloud-file-backup-v1"
    let environment: @Sendable () async -> Environment?
    let cloud: any BackupCloudAccess
    let store: BackupPublishStore
    let work: URL
    var uploadPatience = 30
    var lock = BackupLock.shared

    func scopes() async throws -> [String] {
        guard let environment = await environment() else { return [] }
        let devices = (environment.install.legacyDeviceId.map { [$0] } ?? []) + (try store.requestedConversions())
        return devices.reduce(into: [String]()) { if !$0.contains($1.uuidString) { $0.append($1.uuidString) } }
    }

    func reopens(_ scope: String) async -> Bool {
        guard let environment = await environment() else { return false }
        return !((try? packages(in: directory(environment, scope))) ?? []).isEmpty
    }

    func run(_ step: AppMigrationStep) async throws -> AppMigrationOutcome {
        try await lock.withLock { try await convertNext(step) }
    }

    private func convertNext(_ step: AppMigrationStep) async throws -> AppMigrationOutcome {
        guard let environment = await environment() else { throw AppMigrationWait(reason: .iCloud) }
        var checkpoint = try step.checkpoint(Checkpoint.self) ?? Checkpoint()
        if checkpoint.identity != environment.identity {
            checkpoint = Checkpoint(identity: environment.identity)
            try? FileManager.default.removeItem(at: stagedDirectory)
        }
        // A failed task only runs again after the user retries, so damaged packages get one more attempt then.
        if checkpoint.reported {
            checkpoint.damaged = []
            checkpoint.missing = [:]
            checkpoint.reported = false
        }
        try prepareWork()
        let directory = directory(environment, step.scopeKey)
        let names = try packages(in: directory)
        if let name = names.first(where: { checkpoint.converted[$0] != nil }) {
            try await requireCurrent(environment)
            try deleteIfUnchanged(directory.appendingPathComponent(name), fingerprint: checkpoint.converted[name] ?? "")
            checkpoint.converted[name] = nil
            try step.save(checkpoint: checkpoint, stage: "cleanup")
            return .progressed
        }
        guard let name = names.first(where: { !checkpoint.damaged.contains($0) }) else {
            return try finish(directory, checkpoint: &checkpoint, step: step, own: step.scopeKey == environment.install.legacyDeviceId?.uuidString)
        }
        do {
            let snapshot: FileSnapshot
            if checkpoint.staged[name] != nil, let saved = try? stagedSnapshot(name) {
                snapshot = saved
            } else {
                let (staged, fingerprint) = try await stage(directory.appendingPathComponent(name), environment: environment)
                try saveStaged(staged, name: name)
                checkpoint.staged[name] = fingerprint
                try step.save(checkpoint: checkpoint, stage: "staged")
                snapshot = staged
            }
            try await publish(snapshot, environment: environment)
            checkpoint.converted[name] = checkpoint.staged.removeValue(forKey: name)
            checkpoint.missing[name] = nil
            try? FileManager.default.removeItem(at: stagedURL(name))
            try step.save(checkpoint: checkpoint, stage: "converted", completed: checkpoint.converted.count, total: names.count)
        } catch let wait as AppMigrationWait {
            throw wait
        } catch {
            if case BackupCloudError.missing = error { checkpoint.staged[name] = nil }
            if let reason = waitReason(error, name: name, checkpoint: &checkpoint) {
                try step.save(checkpoint: checkpoint, stage: "waiting")
                throw AppMigrationWait(reason: reason)
            }
            guard error is BackupError || checkpoint.missing[name] != nil else { throw error }
            checkpoint.damaged.insert(name)
            checkpoint.staged[name] = nil
            try step.save(checkpoint: checkpoint, stage: "damaged")
        }
        return .progressed
    }

    private func finish(_ directory: URL, checkpoint: inout Checkpoint, step: AppMigrationStep, own: Bool) throws -> AppMigrationOutcome {
        if !checkpoint.damaged.isEmpty {
            checkpoint.reported = true
            try step.save(checkpoint: checkpoint, stage: "damaged")
            throw LegacyBackupError.damaged(checkpoint.damaged.count)
        }
        if FileManager.default.fileExists(atPath: directory.path), (try FileManager.default.contentsOfDirectory(atPath: directory.path)).isEmpty {
            try cloud.delete(directory)
        }
        if let device = UUID(uuidString: step.scopeKey) { try store.finishConversion(of: device) }
        try store.setMigrationProtected([])
        if own { UserDefaults.standard.removeObject(forKey: "backup.state") }
        return .completed
    }

    // Copies, validates and encodes the package locally, stages it, then proves the staged files rebuild exactly the
    // rows and files that were encoded before anything is published or deleted.
    private func stage(_ package: URL, environment: Environment) async throws -> (FileSnapshot, String) {
        // iCloud tracks an old backup as one package; the files inside it report no download or upload status.
        try await cloud.download([package])
        let manifest = try cloud.read(package) { try BackupArchive.manifest(at: $0) }
        try BackupArchive.requireSpace(at: work, bytes: manifest.byteCount * 3)
        let scratch = work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let local = scratch.appendingPathComponent("package", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let fingerprint = try cloud.read(package) { source in
            try FileManager.default.copyItem(at: source, to: local)
            return SHA256.hash(data: try Data(contentsOf: local.appendingPathComponent("manifest.json"))).hex
        }
        let encoded = try BackupFiles.encode(package: local, validated: try BackupArchive.validate(at: local), into: scratch.appendingPathComponent("encoded"))
        let (library, relative) = location(encoded.snapshot, environment: environment)
        let referenced = Set(encoded.snapshot.segments.map(\.path) + encoded.snapshot.media.map(\.path))
        try store.setMigrationProtected(referenced)
        let known = try store.known(library: relative, identity: environment.identity)
        try await requireCurrent(environment)
        try cloud.write(library) { try BackupLibrary(root: $0).stage(encoded, known: known) }
        try await cloud.download(referenced.map { library.appendingPathComponent($0) })
        let rebuilt = scratch.appendingPathComponent("rebuilt", isDirectory: true)
        let check = try cloud.read(library) { root in
            _ = try BackupFiles.rebuild(encoded.snapshot, from: root, to: rebuilt)
            return try BackupFiles.encode(package: rebuilt, into: scratch.appendingPathComponent("check")).snapshot
        }
        guard check.segments == encoded.snapshot.segments, check.media == encoded.snapshot.media, check.placements == encoded.snapshot.placements else {
            throw BackupError.invalid(.fileDigest)
        }
        return (encoded.snapshot, fingerprint)
    }

    private func publish(_ snapshot: FileSnapshot, environment: Environment) async throws {
        let (library, relative) = location(snapshot, environment: environment)
        let referenced = Set(snapshot.segments.map(\.path) + snapshot.media.map(\.path))
        try await waitForUpload(library, paths: referenced)
        try await requireCurrent(environment)
        let path = try cloud.write(library) { try BackupLibrary(root: $0).publish(snapshot) }
        try await waitForUpload(library, paths: [path])
        try store.addKnown(referenced, library: relative, identity: environment.identity)
        try store.setMigrationProtected([])
    }

    // Snapshots go to the library of the account that made the old backup, never the one signed in now.
    private func location(_ snapshot: FileSnapshot, environment: Environment) -> (URL, String) {
        let library = BackupLibrary.directory(documents: environment.documents, accountId: snapshot.accountId, deviceId: environment.install.deviceId)
        return (library, String(library.path.dropFirst(environment.documents.deletingLastPathComponent().path.count + 1)))
    }

    // The container URL is the same for every Apple ID, so a switch mid-step would write into the new account.
    private func requireCurrent(_ environment: Environment) async throws {
        guard await self.environment()?.identity == environment.identity else { throw AppMigrationWait(reason: .account) }
    }

    private func waitForUpload(_ root: URL, paths: Set<String>) async throws {
        var remaining = try cloud.notUploaded(root, paths: paths)
        for _ in 0..<uploadPatience where !remaining.isEmpty {
            try await Task.sleep(for: .seconds(1))
            remaining = try cloud.notUploaded(root, paths: remaining)
        }
        if !remaining.isEmpty { throw AppMigrationWait(reason: .iCloud) }
    }

    // Files of an old package that iCloud hasn't delivered yet look missing; after a few tries they count as damaged.
    private func waitReason(_ error: Error, name: String, checkpoint: inout Checkpoint) -> AppMigrationWait.Reason? {
        if case BackupError.insufficientSpace = error { return .space }
        if let error = error as? BackupCloudError { return error == .waiting || error == .missing ? .iCloud : nil }
        let error = error as NSError
        if error.domain == NSURLErrorDomain { return .network }
        guard error.domain == NSCocoaErrorDomain else { return nil }
        switch error.code {
        case NSUbiquitousFileNotUploadedDueToQuotaError: return .space
        case NSUbiquitousFileUnavailableError, NSUbiquitousFileUbiquityServerNotAvailable: return .iCloud
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
            let count = (checkpoint.missing[name] ?? 0) + 1
            checkpoint.missing[name] = count
            return count < 5 ? .iCloud : nil
        default: return nil
        }
    }

    private func deleteIfUnchanged(_ package: URL, fingerprint: String) throws {
        guard FileManager.default.fileExists(atPath: package.path) else { return }
        let current = try cloud.read(package) { SHA256.hash(data: try Data(contentsOf: $0.appendingPathComponent("manifest.json"))).hex }
        guard current == fingerprint else { return }
        try cloud.delete(package)
    }

    private func directory(_ environment: Environment, _ scope: String) -> URL {
        environment.documents.appendingPathComponent("Backups/\(scope)", isDirectory: true)
    }

    private func packages(in directory: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { name in
            let real = name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(".icloud".count)) : name
            return real.hasSuffix("." + BackupArchive.pathExtension) ? real : nil
        }.sorted()
    }

    // Steps run one at a time, so any copy left in the work folder is from a step that was killed.
    private func prepareWork() throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        for var url in [work.deletingLastPathComponent(), work] { try url.setResourceValues(values) }
        for item in try FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil) where UUID(uuidString: item.lastPathComponent) != nil {
            try FileManager.default.removeItem(at: item)
        }
    }

    private var stagedDirectory: URL { work.appendingPathComponent("Staged", isDirectory: true) }

    private func stagedURL(_ name: String) -> URL {
        stagedDirectory.appendingPathComponent(SHA256.hash(data: Data(name.utf8)).hex + ".json")
    }

    private func saveStaged(_ snapshot: FileSnapshot, name: String) throws {
        try FileManager.default.createDirectory(at: stagedDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: stagedURL(name), options: .atomic)
    }

    private func stagedSnapshot(_ name: String) throws -> FileSnapshot {
        try JSONDecoder().decode(FileSnapshot.self, from: Data(contentsOf: stagedURL(name)))
    }
}

private extension Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
