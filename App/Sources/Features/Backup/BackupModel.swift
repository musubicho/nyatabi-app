import AppDiagnostics
import CryptoKit
import Foundation
import GRDB
import LedgerPersistence
import Observation
import Synchronization
import UIKit

@MainActor @Observable
final class BackupModel: NSObject {
    static let shared = BackupModel()
    nonisolated static let containerIdentifier = "iCloud.dev.innei.musubicho"
    struct Item: Identifiable {
        var url: URL
        var manifest: BackupManifest?
        var progress: Double?
        var id: URL { url }
    }
    struct Prepared: Identifiable {
        var url: URL
        var manifest: BackupManifest
        var identity: String
        var account: String?
        var id: UUID { manifest.id }
    }
    private struct Saved: Codable {
        var identity: String?
        var automatic = false
        var pending: String?
        var pendingManifest: BackupManifest?
        var success: BackupManifest?
        var successDataset: String?
        var pendingDataset: String?
    }
    private static let stateKey = "backup.state"
    private var saved = UserDefaults.standard.data(forKey: stateKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    private(set) var items: [Item] = []
    private(set) var available = false
    private(set) var phase: String?
    private(set) var progress: Double?
    private(set) var busy = false
    private(set) var installing = false
    var message: String?
    var prepared: Prepared?
    var automatic: Bool { saved.automatic }
    var lastSuccess: BackupManifest? { saved.success }
    var waitingToUpload: Bool { saved.pending != nil }
    private var container: URL?
    private var query: NSMetadataQuery?
    private var operation: Task<Void, Never>?
    private var observation: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var revision: Int64 = 0
    private var due: Task<Void, Never>?
    @ObservationIgnored private var identityObserver: NSObjectProtocol?
    nonisolated private static let identityLock = Mutex(())
    private var deviceId: UUID {
        let key = "backup.deviceId"
        if let raw = UserDefaults.standard.string(forKey: key), let value = UUID(uuidString: raw) { return value }
        let value = UUID()
        UserDefaults.standard.set(value.uuidString, forKey: key)
        return value
    }
    private var account: String? { Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 } }
    private var workRoot: URL { AppServices.dataRoot.appendingPathComponent("BackupWork", isDirectory: true) }
    private let cleanup = Task.detached {
        let root = AppServices.dataRoot.appendingPathComponent("BackupWork", isDirectory: true)
        for item in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let name = item.pathExtension == BackupArchive.pathExtension ? item.deletingPathExtension().lastPathComponent : item.lastPathComponent
            if UUID(uuidString: name) != nil { try? FileManager.default.removeItem(at: item) }
        }
    }

    override private init() {
        super.init()
        identityObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name.NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.identityChanged() }
        }
    }

    private func persist() { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.stateKey) }
    nonisolated static func identity(for token: (any NSCoding & NSObjectProtocol)? = FileManager.default.ubiquityIdentityToken) -> String? {
        identityLock.withLock { _ in
            guard let token else { return nil }
            let key = "backup.identityToken"
            // Opaque tokens promise isEqual, not deterministic archive bytes.
            if let data = UserDefaults.standard.data(forKey: key),
               let decoder = try? NSKeyedUnarchiver(forReadingFrom: data) {
                decoder.requiresSecureCoding = false
                decoder.decodingFailurePolicy = .setErrorAndReturn
                let previous = decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
                decoder.finishDecoding()
                if decoder.error == nil, token.isEqual(previous) {
                    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                }
            }
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: false) else { return nil }
            UserDefaults.standard.set(data, forKey: key)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
    }

    private func identityChanged() {
        guard !installing else { return }
        operation?.cancel()
        due?.cancel()
        poll?.cancel()
        poll = nil
        refreshTask?.cancel()
        query?.stop()
        query = nil
        container = nil
        available = false
        items = []
        discardPrepared()
        saved = Saved(identity: Self.identity())
        persist()
        message = BackupCloudError.accountChanged.localizedDescription
        Task { await start() }
    }

    func start() async {
        await cleanup.value
        guard !AppServices.isRestoring, !DeveloperMode.isSandbox else { return }
        let identity = Self.identity()
        if saved.identity != identity {
            operation?.cancel()
            query?.stop()
            query = nil
            container = nil
            available = false
            items = []
            discardPrepared()
            saved = Saved(identity: identity)
            persist()
        }
        if container == nil {
            let root = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: Self.containerIdentifier) }.value
            guard identity == Self.identity() else { return }
            container = root
            available = root != nil && identity != nil
            if available { startQuery() }
        }
        if observation == nil {
            let store = AppServices.store
            revision = (try? store.backupRevision()) ?? 0
            observation = Task { [weak self] in
                let changes = ValueObservation.tracking { try Int64.fetchOne($0, sql: "SELECT revision FROM backupRevision WHERE id = 1") ?? 0 }.values(in: store.writer)
                do {
                    for try await value in changes {
                        guard let self, !Task.isCancelled else { return }
                        self.revision = value
                        self.checkAutomatic()
                    }
                } catch {
                    await NetworkDiagnostics.shared.record(.init("backup.observe"), phase: "failed", error: error)
                }
            }
        }
        refresh()
        checkAutomatic()
    }

    private func startQuery() {
        guard query == nil else { return }
        let value = NSMetadataQuery()
        value.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        value.predicate = NSPredicate(format: "%K ENDSWITH %@", NSMetadataItemFSNameKey, "." + BackupArchive.pathExtension)
        for name in [NSNotification.Name.NSMetadataQueryDidFinishGathering, NSNotification.Name.NSMetadataQueryDidUpdate] {
            NotificationCenter.default.addObserver(self, selector: #selector(queryChanged), name: name, object: value)
        }
        query = value
        value.start()
    }
    @objc private func queryChanged() { refresh() }

    func refresh() {
        guard refreshTask == nil, let container else { return }
        let identity = saved.identity
        var rows: [Item] = []
        // Metadata URLs and the container URL can differ by the /var ↔ /private/var symlink. Rebuild each row
        // from the container so pending and retention comparisons see the same URL.
        let documents = container.appendingPathComponent("Documents").resolvingSymlinksInPath().path + "/"
        query?.disableUpdates()
        if let query {
            for index in 0..<query.resultCount {
                guard let value = query.result(at: index) as? NSMetadataItem,
                      let found = value.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
                let path = found.resolvingSymlinksInPath().path
                guard path.hasPrefix(documents) else { continue }
                let url = container.appendingPathComponent("Documents/" + path.dropFirst(documents.count))
                let percent = value.value(forAttribute: NSMetadataUbiquitousItemPercentUploadedKey) as? Double
                rows.append(Item(url: url, progress: percent.map { $0 / 100 }))
            }
        }
        query?.enableUpdates()
        let pending = saved.pending.map { container.appendingPathComponent($0) }
        if let pending, !rows.contains(where: { $0.url == pending }) { rows.append(Item(url: pending, manifest: saved.pendingManifest)) }
        let input = rows
        refreshTask = Task {
            defer { refreshTask = nil }
            let result = await Task.detached {
                input.map { item in
                    var item = item
                    let manifestURL = item.url.appendingPathComponent("manifest.json")
                    let downloaded = (try? manifestURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus) == .current
                    if item.manifest == nil, downloaded {
                        item.manifest = try? BackupCloudFiles.coordinated(item.url) { try BackupArchive.manifest(at: $0) }
                    }
                    return item
                }
            }.value
            guard !Task.isCancelled, identity == Self.identity() else { return }
            items = result.sorted { ($0.manifest?.createdAt ?? .distantPast) > ($1.manifest?.createdAt ?? .distantPast) }
            if !busy, let pending, let manifest = saved.pendingManifest {
                do {
                    let complete = try await Task.detached { try BackupCloudFiles.uploaded(pending, manifest: manifest) }.value
                    guard identity == Self.identity() else { return }
                    if complete {
                        saved.success = manifest
                        saved.successDataset = saved.pendingDataset
                        saved.pending = nil
                        saved.pendingManifest = nil
                        persist()
                        phase = nil
                        message = nil
                        await retainLatest()
                        checkAutomatic()
                    } else if !busy {
                        let percent = items.first(where: { $0.url == pending })?.progress
                        phase = percent.map { $0 > 0 && $0 < 1 } == true ? String(localized: "Uploading backup") : String(localized: "Waiting for iCloud upload…")
                        progress = percent.flatMap { $0 > 0 && $0 < 1 ? $0 : nil }
                    }
                } catch {
                    await NetworkDiagnostics.shared.record(.init("icloud.upload"), phase: "failed", error: error)
                    message = NetworkFailure.message(error)
                }
            }
            if saved.pending != nil, poll == nil {
                poll = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, !Task.isCancelled else { return }
                    self.poll = nil
                    self.refresh()
                }
            }
        }
    }

    func setAutomatic(_ enabled: Bool) {
        if enabled {
            do { try authorize() } catch { message = NetworkFailure.message(error); return }
        }
        saved.automatic = enabled
        persist()
        checkAutomatic()
    }
    private func checkAutomatic() {
        due?.cancel()
        due = nil
        guard !AppServices.needsDataRecovery, automatic, available, !busy, !waitingToUpload, prepared == nil,
              BillingModel.shared.isPro else { return }
        let sameDataset = saved.successDataset == AppServices.store.writer.path
        if BackupArchive.automaticBackupIsDue(last: saved.success, revision: sameDataset ? revision : nil) { backUp(); return }
        if let last = saved.success, !sameDataset || last.revision != revision {
            let delay = max(1, last.createdAt.addingTimeInterval(86_400).timeIntervalSinceNow)
            due = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.checkAutomatic()
            }
        }
    }
    private func authorize(identity: String? = nil, account: String? = nil) throws {
        guard BillingModel.shared.isPro else { throw BackupCloudError.proRequired }
        guard available else { throw BackupCloudError.unavailable }
        guard Self.identity() != nil else { throw BackupCloudError.signedOut }
        if let identity, identity != Self.identity() { throw BackupCloudError.iCloudChanged }
        if let account, account != self.account { throw BackupCloudError.accountChanged }
        guard !AppServices.isRestoring else { throw BackupError.storeClosed }
    }
    private func workDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: workRoot, withIntermediateDirectories: true)
        var root = workRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        operation = Task {
            let background = UIApplication.shared.beginBackgroundTask(withName: "icloud-backup") { [weak self] in
                Task { @MainActor in self?.cancel() }
            }
            defer {
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
                busy = false
                operation = nil
                progress = nil
                if !waitingToUpload { phase = nil }
            }
            let trace = NetworkDiagnostics.Request("icloud.backup")
            await NetworkDiagnostics.shared.record(trace, phase: "started")
            do {
                try await work()
                await NetworkDiagnostics.shared.record(trace, phase: "completed")
            } catch is CancellationError {
                await NetworkDiagnostics.shared.record(trace, phase: "cancelled")
            } catch {
                await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
                message = NetworkFailure.message(error)
            }
        }
    }
    private func background<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task.detached(operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func retainLatest() async {
        let ownDirectory = container?.appendingPathComponent("Documents/Backups/" + deviceId.uuidString).standardizedFileURL
        let own = items.filter { $0.url.deletingLastPathComponent().standardizedFileURL == ownDirectory }
        var successful: [Item] = []
        for var item in own {
            guard saved.identity == Self.identity() else { return }
            do {
                if item.manifest == nil {
                    let url = item.url
                    item.manifest = try await background {
                        try await BackupCloudFiles.download(url.appendingPathComponent("manifest.json"))
                        return try BackupCloudFiles.coordinated(url) { try BackupArchive.manifest(at: $0) }
                    }
                }
                guard let manifest = item.manifest, manifest.deviceId == deviceId else { continue }
                let url = item.url
                if try await background({ try BackupCloudFiles.uploaded(url, manifest: manifest) }) { successful.append(item) }
            } catch {
                await NetworkDiagnostics.shared.record(.init("icloud.retain"), phase: "failed", error: error)
                message = NetworkFailure.message(error)
                return
            }
        }
        let excess = Set(BackupArchive.excessBackups(successful.compactMap(\.manifest), deviceId: deviceId))
        for item in successful where item.manifest.map({ excess.contains($0.id) }) == true {
            guard saved.identity == Self.identity() else { return }
            do {
                try await background { try BackupCloudFiles.coordinated(item.url, deleting: true) { try FileManager.default.removeItem(at: $0) } }
                items.removeAll { $0.url == item.url }
            } catch {
                await NetworkDiagnostics.shared.record(.init("icloud.retain"), phase: "failed", error: error)
                message = NetworkFailure.message(error)
                return
            }
        }
    }
}

extension BackupModel {
    func backUp() {
        guard !AppServices.needsDataRecovery else { return }
        guard !waitingToUpload else { refresh(); return }
        run {
            try self.authorize()
            guard let identity = Self.identity() else { throw BackupCloudError.signedOut }
            let account = self.account
            let store = AppServices.store, device = self.deviceId, name = UIDevice.current.name
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
            let staging = try self.workDirectory().appendingPathExtension(BackupArchive.pathExtension)
            defer { try? FileManager.default.removeItem(at: staging) }
            self.phase = String(localized: "Creating backup…")
            let manifest = try await self.background { try store.makeBackup(at: staging, deviceId: device, deviceName: name, appVersion: version, accountId: account) }
            try Task.checkCancellation()
            try self.authorize(identity: identity, account: account)
            guard account == self.account else { throw BackupCloudError.accountChanged }
            let relative = "Documents/Backups/\(device.uuidString)/\(Int(manifest.createdAt.timeIntervalSince1970))-\(manifest.id.uuidString).\(BackupArchive.pathExtension)"
            guard let container = self.container else { throw BackupCloudError.noContainer }
            let destination = container.appendingPathComponent(relative)
            self.saved.pending = relative
            self.saved.pendingManifest = manifest
            self.saved.pendingDataset = store.writer.path
            self.persist()
            self.phase = String(localized: "Waiting for iCloud upload…")
            do {
                try await self.background {
                    try Task.checkCancellation()
                    guard Self.identity() == identity else { throw BackupCloudError.iCloudChanged }
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    // setUbiquitous coordinates the move with iCloud's file presenters.
                    try FileManager.default.setUbiquitous(true, itemAt: staging, destinationURL: destination)
                }
            } catch {
                if self.saved.identity == identity, !FileManager.default.fileExists(atPath: destination.path) {
                    self.saved.pending = nil
                    self.saved.pendingManifest = nil
                    self.persist()
                }
                throw error
            }
            self.refresh()
        }
    }

    func prepare(_ item: Item) {
        run {
            try self.authorize()
            guard let identity = Self.identity() else { throw BackupCloudError.signedOut }
            let account = self.account, actor = AppServices.actorId
            self.phase = String(localized: "Downloading backup…")
            let source = item.url
            let manifest = try await self.background {
                try await BackupCloudFiles.download(source.appendingPathComponent("manifest.json"))
                return try BackupCloudFiles.coordinated(source) { try BackupArchive.manifest(at: $0) }
            }
            if let owner = manifest.accountId, owner != account { throw BackupError.otherAccount }
            try BackupArchive.requireSpace(at: AppServices.dataRoot, bytes: manifest.byteCount * 3)
            for (index, file) in manifest.files.enumerated() {
                try await self.background { try await BackupCloudFiles.download(source.appendingPathComponent(file.path)) }
                self.progress = Double(index + 1) / Double(max(manifest.files.count, 1))
            }
            self.phase = String(localized: "Checking backup…")
            let destination = try self.workDirectory()
            do {
                _ = try await self.background {
                    try BackupCloudFiles.coordinated(source) {
                        try BackupArchive.prepareRestore(from: $0, to: destination, accountId: account, actorId: actor)
                    }
                }
                try Task.checkCancellation()
                try self.authorize(identity: identity, account: account)
                guard account == self.account else { throw BackupCloudError.accountChanged }
                self.prepared = Prepared(url: destination, manifest: manifest, identity: identity, account: account)
            } catch { try? FileManager.default.removeItem(at: destination); throw error }
        }
    }
    func cancel() { if !installing { operation?.cancel() } }
    func discardPrepared() {
        if let prepared { try? FileManager.default.removeItem(at: prepared.url) }
        prepared = nil
    }
    func restore() {
        guard let prepared else { return }
        run {
            try self.authorize(identity: prepared.identity, account: prepared.account)
            guard prepared.account == self.account else { throw BackupCloudError.accountChanged }
            self.installing = true
            defer { self.installing = false }
            self.phase = String(localized: "Restoring your data…")
            self.observation?.cancel()
            await self.observation?.value
            self.observation = nil
            defer { self.discardPrepared(); Task { await self.start() } }
            do { try await AppServices.installBackup(prepared: prepared.url, accountId: prepared.account) }
            catch {
                Toast.show(NetworkFailure.message(error), style: .failure)
                throw error
            }
        }
    }
    func delete(_ item: Item) {
        run {
            let identity = Self.identity()
            let url = item.url
            guard identity == self.saved.identity, self.available else { throw BackupCloudError.unavailable }
            do {
                try await self.background { try BackupCloudFiles.coordinated(url, deleting: true) { try FileManager.default.removeItem(at: $0) } }
            } catch CocoaError.fileNoSuchFile {} // A user may already have removed the pending package in Files.
            self.items.removeAll { $0.url == url }
            if self.saved.pending.map({ self.container?.appendingPathComponent($0) == url }) == true {
                self.saved.pending = nil
                self.saved.pendingManifest = nil
                self.phase = nil
                self.persist()
            }
        }
    }
}
