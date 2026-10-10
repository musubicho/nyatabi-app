import Foundation

// Journal each point before queueing a batch; keep batches until the phone acknowledges its durable import.
@MainActor
final class WatchLocationOutbox {
    private let directory: URL
    private var current: WatchLocationBatch?
    private var handle: FileHandle?
    private var journal: URL?

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Footprints", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    func recover() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where url.pathExtension == "jsonl" {
            let lines = try Data(contentsOf: url).split(separator: 10)
            guard let header = lines.first else { continue }
            var batch = try JSONDecoder().decode(WatchLocationBatch.self, from: Data(header))
            batch.points = try lines.dropFirst().map { try JSONDecoder().decode(WatchLocationPoint.self, from: Data($0)) }
            try save(batch)
            try FileManager.default.removeItem(at: url)
        }
    }

    func append(_ point: WatchLocationPoint, captureID: UUID) throws -> Int {
        if current?.captureID != captureID {
            try flush()
            let batch = WatchLocationBatch(id: UUID(), captureID: captureID, points: [])
            let url = directory.appending(path: "\(batch.id.uuidString).jsonl")
            var header = try JSONEncoder().encode(batch)
            header.append(10)
            try header.write(to: url, options: [.withoutOverwriting, .completeFileProtectionUntilFirstUserAuthentication])
            handle = try FileHandle(forWritingTo: url)
            try handle?.seekToEnd()
            current = batch
            journal = url
        }
        var data = try JSONEncoder().encode(point)
        data.append(10)
        guard let handle else { throw CocoaError(.fileWriteUnknown) }
        try handle.write(contentsOf: data)
        current?.points.append(point)
        return current?.points.count ?? 0
    }

    func flush() throws {
        guard let current, let journal else { return }
        try handle?.synchronize()
        try handle?.close()
        handle = nil
        try save(current)
        try FileManager.default.removeItem(at: journal)
        self.current = nil
        self.journal = nil
    }

    func batches() throws -> [(id: UUID, data: Data)] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let data = try Data(contentsOf: url)
                return (try JSONDecoder().decode(WatchLocationBatch.self, from: data).id, data)
            }
    }

    func acknowledge(_ id: UUID) throws {
        let url = directory.appending(path: "\(id.uuidString).json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func save(_ batch: WatchLocationBatch) throws {
        try JSONEncoder().encode(batch).write(to: directory.appending(path: "\(batch.id.uuidString).json"),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
