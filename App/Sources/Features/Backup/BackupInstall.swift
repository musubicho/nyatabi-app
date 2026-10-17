import Foundation
import LedgerPersistence

// Excluded from device backups, so a phone restored or transferred from another one gets its own backup directory
// instead of sharing (and pruning) the original phone's files.
struct BackupInstall: Codable, Equatable {
    let deviceId: UUID
    let legacyDeviceId: UUID?

    static func url(root: URL) -> URL { root.appendingPathComponent("BackupInstall.json") }

    static func current(root: URL = AppServices.dataRoot, defaults: UserDefaults = .standard) throws -> BackupInstall {
        let url = url(root: root)
        if FileManager.default.fileExists(atPath: url.path) {
            return try JSONDecoder().decode(BackupInstall.self, from: Data(contentsOf: url))
        }
        let install = BackupInstall(deviceId: UUID(), legacyDeviceId: defaults.string(forKey: "backup.deviceId").flatMap(UUID.init(uuidString:)))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var draft = root.appendingPathComponent(".BackupInstall-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: draft) }
        try JSONEncoder().encode(install).write(to: draft)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try draft.setResourceValues(values)
        // Launch paths ask concurrently; link() fails if another caller already placed the marker, so all callers agree.
        if link(draft.path, url.path) != 0 {
            guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return try JSONDecoder().decode(BackupInstall.self, from: Data(contentsOf: url))
        }
        return install
    }
}

struct BackupSummary: Codable, Equatable, Identifiable {
    var id: UUID
    var createdAt: Date
    var deviceId: UUID
    var deviceName: String
    var accountId: String?
    var revision: Int64
    var byteCount: Int64
    var ledgerCount: Int
    var expenseCount: Int
    var missingCloudImages: Int
    var omittedFiles: Int
    var mediaCount: Int?
    var addedBytes: Int64?

    init(_ snapshot: FileSnapshot) {
        id = snapshot.id
        createdAt = snapshot.createdAt
        deviceId = snapshot.deviceId
        deviceName = snapshot.deviceName
        accountId = snapshot.accountId
        revision = snapshot.revision
        byteCount = snapshot.byteCount
        ledgerCount = snapshot.ledgerCount
        expenseCount = snapshot.expenseCount
        missingCloudImages = snapshot.missingCloudImages
        omittedFiles = snapshot.omittedFiles.count
        mediaCount = snapshot.media.count
    }

    init(_ manifest: BackupManifest) {
        id = manifest.id
        createdAt = manifest.createdAt
        deviceId = manifest.deviceId
        deviceName = manifest.deviceName
        accountId = manifest.accountId
        revision = manifest.revision
        byteCount = manifest.byteCount
        ledgerCount = manifest.ledgerCount
        expenseCount = manifest.expenseCount
        missingCloudImages = manifest.missingCloudImages
        omittedFiles = manifest.omittedFiles.count
    }
}

struct BackupPending: Codable, Equatable {
    var library: String
    var snapshotId: UUID
    var snapshotPath: String?
    var protected: Set<String>
    var awaiting: Set<String>
    var identity: String
    var account: String?
    var dataset: String
    var revision: Int64
    var summary: BackupSummary?
    var staged = false
    var browse: BackupBrowse.Result?
    var uploading: Int?
}

// Kept on this device only: what an unfinished publish still needs, and which published files this installation verified.
struct BackupPublishStore {
    let root: URL

    static let shared = BackupPublishStore(root: AppServices.dataRoot.appendingPathComponent("BackupPublish", isDirectory: true))

    private var pendingURL: URL { root.appendingPathComponent("pending.json") }
    private var snapshotURL: URL { root.appendingPathComponent("pending-snapshot.json") }
    // The library path is the same under every Apple ID, so what one iCloud account holds says nothing about another.
    private func knownURL(_ library: String, identity: String) -> URL {
        root.appendingPathComponent("known-\(identity.prefix(16))-" + library.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    func pending() throws -> BackupPending? {
        guard FileManager.default.fileExists(atPath: pendingURL.path) else { return nil }
        return try JSONDecoder().decode(BackupPending.self, from: Data(contentsOf: pendingURL))
    }

    // Read once at launch: a publish whose staging never finished lost the files it was writing, so it starts over.
    func resumablePending() throws -> BackupPending? {
        guard let pending = try pending() else { return nil }
        if pending.staged { return pending }
        try clear()
        return nil
    }

    func save(_ pending: BackupPending) throws {
        try write(JSONEncoder().encode(pending), to: pendingURL)
    }

    func pendingSnapshot() throws -> FileSnapshot? {
        guard FileManager.default.fileExists(atPath: snapshotURL.path) else { return nil }
        return try JSONDecoder().decode(FileSnapshot.self, from: Data(contentsOf: snapshotURL))
    }

    func save(_ snapshot: FileSnapshot) throws {
        try write(JSONEncoder().encode(snapshot), to: snapshotURL)
    }

    func clear() throws {
        for url in [pendingURL, snapshotURL, browseDirectory] where FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    var browseDirectory: URL { root.appendingPathComponent("Browse", isDirectory: true) }

    func clearedBrowseDirectory() throws -> URL {
        if FileManager.default.fileExists(atPath: browseDirectory.path) { try FileManager.default.removeItem(at: browseDirectory) }
        try FileManager.default.createDirectory(at: browseDirectory, withIntermediateDirectories: true)
        return browseDirectory
    }

    func known(library: String, identity: String) throws -> Set<String> {
        let url = knownURL(library, identity: identity)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: url))
    }

    func addKnown(_ paths: some Sequence<String>, library: String, identity: String) throws {
        try write(JSONEncoder().encode(try known(library: library, identity: identity).union(paths)), to: knownURL(library, identity: identity))
    }

    func removeKnown(_ paths: some Sequence<String>, library: String, identity: String) throws {
        try write(JSONEncoder().encode(try known(library: library, identity: identity).subtracting(paths)), to: knownURL(library, identity: identity))
    }

    private var requestsURL: URL { root.appendingPathComponent("conversions.json") }
    private var migrationURL: URL { root.appendingPathComponent("migration-protected.json") }

    func requestedConversions() throws -> [UUID] {
        guard FileManager.default.fileExists(atPath: requestsURL.path) else { return [] }
        return try JSONDecoder().decode([UUID].self, from: Data(contentsOf: requestsURL))
    }

    func requestConversion(of device: UUID) throws {
        let current = try requestedConversions()
        guard !current.contains(device) else { return }
        try write(JSONEncoder().encode(current + [device]), to: requestsURL)
    }

    func finishConversion(of device: UUID) throws {
        try write(JSONEncoder().encode(try requestedConversions().filter { $0 != device }), to: requestsURL)
    }

    func migrationProtected() throws -> Set<String> {
        guard FileManager.default.fileExists(atPath: migrationURL.path) else { return [] }
        return try JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: migrationURL))
    }

    func setMigrationProtected(_ paths: Set<String>) throws {
        try write(JSONEncoder().encode(paths), to: migrationURL)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
