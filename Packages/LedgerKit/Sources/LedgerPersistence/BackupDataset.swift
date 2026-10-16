import Foundation

// A single atomic pointer selects the DB and both attachment directories together.
public struct BackupDataset: Sendable {
    public let root: URL

    private struct State: Codable {
        var active: UUID?
        var previous: UUID?
        var pending: Bool
    }

    public init(root: URL) { self.root = root }
    private var pointer: URL { root.appendingPathComponent("dataset.json") }
    private var datasets: URL { root.appendingPathComponent("Datasets", isDirectory: true) }

    private func read() throws -> State {
        guard FileManager.default.fileExists(atPath: pointer.path) else { return State(active: nil, previous: nil, pending: false) }
        return try JSONDecoder().decode(State.self, from: Data(contentsOf: pointer))
    }

    private func write(_ state: State) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: pointer, options: .atomic)
    }

    private func directory(_ id: UUID?) -> URL {
        id.map { datasets.appendingPathComponent($0.uuidString, isDirectory: true) } ?? root
    }

    public func currentDirectory() throws -> URL { directory(try read().active) }

    // Called before opening any store. An interrupted, uncommitted switch always returns to the protected data.
    public func recoverInterruptedRestore() throws {
        let state = try read()
        if state.pending { try rollback() }
    }

    // Caller must have stopped services and closed the old store. Its directory remains the protection copy.
    public func install(prepared: URL) throws {
        let old = try read()
        guard !old.pending else { throw BackupError.storeClosed }
        let id = UUID()
        var prepared = prepared
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try prepared.setResourceValues(values)
        try FileManager.default.createDirectory(at: datasets, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: prepared, to: directory(id))
        do { try write(State(active: id, previous: old.active, pending: true)) }
        catch { try? FileManager.default.removeItem(at: directory(id)); throw error }
    }

    // Commit only after the replacement store was opened successfully. Keep the previous dataset.
    public func commit() throws {
        var state = try read()
        guard state.pending else { throw BackupError.invalid(.notPending) }
        state.pending = false
        try write(state)
    }

    public func rollback() throws {
        let state = try read()
        guard state.pending else { return }
        try write(State(active: state.previous, previous: nil, pending: false))
    }

    // At a later successful launch, retain current + previous and remove only private, UUID-named orphans.
    public func pruneOrphans() throws {
        let state = try read()
        guard !state.pending else { return }
        let keep = Set([state.active, state.previous].compactMap { $0 })
        for item in (try? FileManager.default.contentsOfDirectory(at: datasets, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? [] {
            guard let id = UUID(uuidString: item.lastPathComponent), !keep.contains(id),
                  try item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { continue }
            try FileManager.default.removeItem(at: item)
        }
        // Once both retained datasets live in Datasets, the legacy layout is no longer a protection copy.
        if state.active != nil, state.previous != nil {
            for name in ["ledger.sqlite", "ledger.sqlite-wal", "ledger.sqlite-shm", "Receipts", "Attachments", "Blobs"] {
                let item = root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: item.path) { try FileManager.default.removeItem(at: item) }
            }
        }
    }
}
