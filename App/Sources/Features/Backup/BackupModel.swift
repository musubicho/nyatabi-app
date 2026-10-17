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
    nonisolated static let containerIdentifier = Bundle.main.object(forInfoDictionaryKey: "NyatabiICloudContainer") as? String ?? "iCloud.dev.innei.musubicho"
    nonisolated static let snapshotNamePattern = "*Z-*.json"
    struct Item: Identifiable {
        enum Kind { case snapshot, legacy }
        var url: URL
        var kind: Kind
        var summary: BackupSummary?
        var progress: Double?
        var id: URL { url }
        var deviceId: UUID? {
            kind == .snapshot ? UUID(uuidString: url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent) : nil
        }
    }
    enum RestoreStep { case download, check, ready }
    struct Prepared: Identifiable {
        var url: URL
        var summary: BackupSummary
        var ledgers: [BackupLedgerPreview]
        var identity: String
        var account: String?
        var id: UUID { summary.id }
    }
    struct Saved: Codable {
        var identity: String?
        var automatic = false
        var success: BackupSummary?
        var successDataset: String?
        var libraryBytes: Int64?
        var browseStale: Bool?
    }
    private struct LegacySaved: Codable {
        var identity: String?
        var automatic = false
    }
    private static let stateKey = "backup.files.state"
    private static let legacyStateKey = "backup.state"
    var saved: Saved = UserDefaults.standard.data(forKey: stateKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        ?? UserDefaults.standard.data(forKey: legacyStateKey).flatMap { try? JSONDecoder().decode(LegacySaved.self, from: $0) }
            .map { Saved(identity: $0.identity, automatic: $0.automatic) }
        ?? Saved()
    var items: [Item] = []
    private(set) var available = false
    var phase: String?
    var progress: Double?
    private(set) var busy = false
    var installing = false
    var message: String?
    var prepared: Prepared?
    var restoreStep: RestoreStep?
    var restoreFailure: String?
    var pending: BackupPending? = try? BackupPublishStore.shared.resumablePending()
    var automatic: Bool { saved.automatic }
    var lastSuccess: BackupSummary? { saved.success }
    var waitingToUpload: Bool { pending != nil }
    var container: URL?
    var install: BackupInstall?
    @ObservationIgnored let publishStore = BackupPublishStore.shared
    private var query: NSMetadataQuery?
    var operation: Task<Void, Never>?
    var observation: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var poll: Task<Void, Never>?
    private var revision: Int64 = 0
    private var due: Task<Void, Never>?
    @ObservationIgnored private var identityObserver: NSObjectProtocol?
    nonisolated private static let identityLock = Mutex(())
    var account: String? { Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 } }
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

    func persist() { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.stateKey) }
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
        AppMigrationCoordinator.shared.suspend()
        reset(identity: Self.identity())
        message = BackupCloudError.accountChanged.localizedDescription
        Task {
            await start()
            AppMigrationCoordinator.shared.resume()
        }
    }

    // The previous iCloud account's unfinished publish stops here; its files stay in that account's directory.
    private func reset(identity: String?) {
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
        abandonPending()
        saved = Saved(identity: identity)
        persist()
    }

    func abandonPending() {
        do { try publishStore.clear() } catch {
            Task { await NetworkDiagnostics.shared.record(.init("icloud.pending"), phase: "failed", error: error) }
        }
        pending = nil
        phase = nil
    }

    func start() async {
        await cleanup.value
        guard !AppServices.isRestoring, !DeveloperMode.isSandbox else { return }
        let identity = Self.identity()
        if saved.identity != identity { reset(identity: identity) }
        if install == nil {
            do { install = try await Task.detached { try BackupInstall.current() }.value } catch {
                await NetworkDiagnostics.shared.record(.init("icloud.install"), phase: "failed", error: error)
                message = NetworkFailure.message(error)
            }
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
        value.predicate = NSPredicate(format: "%K LIKE %@ OR %K ENDSWITH %@", NSMetadataItemFSNameKey, Self.snapshotNamePattern,
                                      NSMetadataItemFSNameKey, "." + BackupArchive.pathExtension)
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
        // from the container so comparisons with paths built from the container see the same URL.
        let documents = container.appendingPathComponent("Documents").resolvingSymlinksInPath().path + "/"
        query?.disableUpdates()
        if let query {
            for index in 0..<query.resultCount {
                guard let value = query.result(at: index) as? NSMetadataItem,
                      let found = value.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
                let path = found.resolvingSymlinksInPath().path
                guard path.hasPrefix(documents) else { continue }
                let relative = String(path.dropFirst(documents.count))
                let legacy = found.pathExtension == BackupArchive.pathExtension
                guard legacy || (relative.hasPrefix("FileBackups/") && found.deletingLastPathComponent().lastPathComponent == "Snapshots") else { continue }
                let percent = value.value(forAttribute: NSMetadataUbiquitousItemPercentUploadedKey) as? Double
                rows.append(Item(url: container.appendingPathComponent("Documents/" + relative), kind: legacy ? .legacy : .snapshot, progress: percent.map { $0 / 100 }))
            }
        }
        query?.enableUpdates()
        let input = rows
        refreshTask = Task {
            defer { refreshTask = nil }
            let result = await Task.detached { input.map(Self.summarized) }.value
            guard !Task.isCancelled, identity == Self.identity() else { return }
            items = result.sorted { ($0.summary?.createdAt ?? .distantPast) > ($1.summary?.createdAt ?? .distantPast) }
            if !busy, pending != nil { await confirmPublish() }
            if pending != nil, poll == nil {
                poll = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, !Task.isCancelled else { return }
                    self.poll = nil
                    self.refresh()
                }
            }
        }
    }

    nonisolated private static func summarized(_ item: Item) -> Item {
        var item = item
        let downloaded = (try? item.url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus) == .current
        guard item.summary == nil, downloaded else { return item }
        switch item.kind {
        case .legacy: item.summary = (try? BackupCloudFiles.coordinated(item.url) { try BackupArchive.manifest(at: $0) }).map(BackupSummary.init)
        case .snapshot: item.summary = (try? BackupCloudFiles.coordinated(item.url) { try BackupLibrary.snapshot(at: $0) }).map(BackupSummary.init)
        }
        return item
    }

    func setAutomatic(_ enabled: Bool) {
        if enabled {
            do { try authorize() } catch { message = NetworkFailure.message(error); return }
        }
        saved.automatic = enabled
        persist()
        checkAutomatic()
    }
    func checkAutomatic() {
        due?.cancel()
        due = nil
        guard !AppServices.needsDataRecovery, automatic, available, !busy, !waitingToUpload, prepared == nil,
              BillingModel.shared.isPro else { return }
        let sameDataset = saved.successDataset == AppServices.store.writer.path
        let last = saved.success
        if BackupArchive.automaticBackupIsDue(lastCreatedAt: last?.createdAt, lastRevision: last?.revision, revision: sameDataset ? revision : nil) { backUp(); return }
        if let last, !sameDataset || last.revision != revision {
            let delay = max(1, last.createdAt.addingTimeInterval(86_400).timeIntervalSinceNow)
            due = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                self?.checkAutomatic()
            }
        }
    }
    func authorize(identity: String? = nil, account: String? = nil) throws {
        guard BillingModel.shared.isPro else { throw BackupCloudError.proRequired }
        guard available, install != nil else { throw BackupCloudError.unavailable }
        guard Self.identity() != nil else { throw BackupCloudError.signedOut }
        if let identity, identity != Self.identity() { throw BackupCloudError.iCloudChanged }
        if let account, account != self.account { throw BackupCloudError.accountChanged }
        guard !AppServices.isRestoring else { throw BackupError.storeClosed }
    }
    func workDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: workRoot, withIntermediateDirectories: true)
        var root = workRoot
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return root.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
    func run(failure: ((String) -> Void)? = nil, _ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        if failure == nil { message = nil }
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
                if let failure { failure(NetworkFailure.message(error)) } else { message = NetworkFailure.message(error) }
            }
        }
    }
    #if DEBUG
    func debugShow(available: Bool, busy: Bool) {
        self.available = available
        self.busy = busy
    }
    #endif
    func background<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let task = Task.detached(operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}
