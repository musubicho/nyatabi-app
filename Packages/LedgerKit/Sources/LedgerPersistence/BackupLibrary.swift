import CryptoKit
import Foundation

// One installation's backup directory. Only the installation that owns it writes or removes files here.
public struct BackupLibrary: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    public static func directory(documents: URL, accountId: String?, deviceId: UUID) -> URL {
        let scope = accountId.map { "account-" + SHA256.hash(data: Data($0.utf8)).hex.prefix(16) } ?? "local-\(deviceId.uuidString)"
        return documents.appendingPathComponent("FileBackups/\(scope)/\(deviceId.uuidString)", isDirectory: true)
    }

    @discardableResult
    public func stage(_ encoded: EncodedSnapshot, known: Set<String>) throws -> [String] {
        try BackupFiles.write(encoded, to: root, known: known)
    }

    // Written last, after every file it names is in place and uploaded.
    public func publish(_ snapshot: FileSnapshot) throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let path = "Snapshots/\(formatter.string(from: snapshot.createdAt))-\(snapshot.id.uuidString).json"
        let url = root.appendingPathComponent(path)
        let data = try Self.encoder.encode(snapshot)
        if FileManager.default.fileExists(atPath: url.path) {
            guard try Data(contentsOf: url) == data else { throw BackupError.invalid(.packageExists) }
            return path
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return path
    }

    public func snapshotPaths() throws -> [String] {
        try files(in: "Snapshots").filter { $0.hasSuffix(".json") }.sorted()
    }

    public func snapshot(at path: String) throws -> FileSnapshot {
        try Self.snapshot(at: root.appendingPathComponent(path))
    }

    public static func snapshot(at url: URL) throws -> FileSnapshot {
        try BackupArchive.regularFile(url, maximum: 16_000_000)
        let value = try JSONDecoder().decode(FileSnapshot.self, from: Data(contentsOf: url))
        guard value.format == BackupFiles.format, value.version == 1 else { throw BackupError.unsupported }
        return value
    }

    // Any snapshot that cannot be read stops the whole pass: a file is removed only when no readable snapshot could need it.
    public func retain(keep: Int, protected: Set<String>, remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) throws -> [String] {
        let snapshots = try snapshotPaths().map { (path: $0, value: try snapshot(at: $0)) }
        var removed: [String] = []
        var referenced = protected
        // Converted history from another device keeps its own seven instead of crowding out this device's.
        for group in Dictionary(grouping: snapshots, by: \.value.deviceId).values {
            let ordered = group.sorted { ($0.value.createdAt, $0.path) > ($1.value.createdAt, $1.path) }
            for item in ordered.dropFirst(keep) {
                try remove(root.appendingPathComponent(item.path))
                removed.append(item.path)
            }
            for item in ordered.prefix(keep) {
                referenced.formUnion(item.value.segments.map(\.path))
                referenced.formUnion(item.value.media.map(\.path))
            }
        }
        for directory in ["Records", "Media"] {
            for (path, actual) in try entries(in: directory) where !referenced.contains(path) {
                try remove(root.appendingPathComponent(actual))
                removed.append(path)
            }
        }
        return removed
    }

    // Snapshot sizes overlap because they share files; this is what all of them occupy together.
    public func usage() throws -> Int64 {
        var sizes: [String: Int64] = [:]
        for path in try snapshotPaths() {
            let value = try snapshot(at: path)
            for segment in value.segments { sizes[segment.path] = segment.size }
            for media in value.media { sizes[media.path] = media.size }
        }
        return sizes.values.reduce(0, +)
    }

    private func files(in directory: String) throws -> [String] {
        try entries(in: directory).map(\.path)
    }

    // Evicted iCloud items can be listed as ".name.icloud" placeholders; report them under the name they stand for.
    private func entries(in directory: String) throws -> [(path: String, actual: String)] {
        let base = root.appendingPathComponent(directory)
        guard FileManager.default.fileExists(atPath: base.path) else { return [] }
        guard let items = FileManager.default.enumerator(atPath: base.path) else { throw BackupError.invalid(.layoutUnreadable) }
        var result: [(path: String, actual: String)] = []
        for case let relative as String in items {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: base.appendingPathComponent(relative).path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            let actual = "\(directory)/\(relative)"
            let parts = actual.split(separator: "/").map(String.init)
            guard var name = parts.last else { continue }
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(".icloud".count))
            } else if name.hasPrefix("."), name.hasSuffix(".partial") {
                result.append((actual, actual))
                continue
            } else if name.hasPrefix(".") { continue }
            result.append(((parts.dropLast() + [name]).joined(separator: "/"), actual))
        }
        return result
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()
}
