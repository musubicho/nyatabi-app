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
        if current != nil { try flush() }
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where url.pathExtension == "jsonl" {
            let lines = try Data(contentsOf: url).split(separator: 10)
            guard let header = lines.first else { continue }
            var batch = try JSONDecoder().decode(WatchLocationBatch.self, from: Data(header))
            for (index, line) in lines.dropFirst().enumerated() {
                do { batch.points.append(try JSONDecoder().decode(WatchLocationPoint.self, from: Data(line))) }
                catch {
                    // A power loss may interrupt the final append; earlier complete points remain durable.
                    guard index == lines.count - 2 else { throw error }
                }
            }
            try save(batch)
            try FileManager.default.removeItem(at: url)
        }
    }

    func append(_ point: WatchLocationPoint, captureID: UUID, recording: WatchRecording? = nil) throws -> Int {
        if current?.captureID != captureID {
            try flush()
            let batch = WatchLocationBatch(id: UUID(), captureID: captureID, points: [], recording: recording)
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

    func batches(excluding ids: Set<String> = []) throws -> [(id: UUID, data: Data)] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !ids.contains($0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let data = try Data(contentsOf: url)
                return (try JSONDecoder().decode(WatchLocationBatch.self, from: data).id, data)
            }
    }

    func pendingCount() throws -> Int {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { ["json", "jsonl", "checkin"].contains($0.pathExtension) }.count
    }

    func acknowledge(_ id: UUID) throws {
        let url = directory.appending(path: "\(id.uuidString).json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func saveCheckIn(_ checkIn: WatchLocationCheckIn) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(checkIn).write(to: directory.appending(path: "\(checkIn.id.uuidString).checkin"),
                                               options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func checkIns() throws -> [WatchLocationCheckIn] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "checkin" }
            .map { try JSONDecoder().decode(WatchLocationCheckIn.self, from: Data(contentsOf: $0)) }
            .sorted { $0.point.at > $1.point.at }
    }

    func acknowledgeCheckIn(_ id: UUID) throws {
        let url = directory.appending(path: "\(id.uuidString).checkin")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func save(_ batch: WatchLocationBatch) throws {
        try JSONEncoder().encode(batch).write(to: directory.appending(path: "\(batch.id.uuidString).json"),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
