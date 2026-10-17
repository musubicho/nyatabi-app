import CryptoKit
import Foundation
import Synchronization

protocol AppMigration: Sendable {
    var id: String { get }
    func scopes() async throws -> [String]
    // One bounded step. Saves its checkpoint through the step before returning, and must be safe to repeat after a crash.
    func run(_ step: AppMigrationStep) async throws -> AppMigrationOutcome
    // A completed scope that has new work again, such as old files another device wrote later, runs once more.
    func reopens(_ scope: String) async -> Bool
}

extension AppMigration {
    func reopens(_ scope: String) async -> Bool { false }
}

enum AppMigrationOutcome: Sendable { case progressed, completed }

struct AppMigrationWait: Error, Sendable {
    enum Reason: String, Codable, Sendable { case network, iCloud, space, account }
    let reason: Reason
}

struct AppMigrationState: Codable, Equatable, Sendable, Identifiable {
    enum Phase: String, Codable, Sendable { case pending, running, waiting, failed, completed }

    var id: String
    var scope: String
    var phase = Phase.pending
    var checkpointVersion = 1
    var checkpoint: Data?
    var stage: String?
    var completed: Int?
    var total: Int?
    var waitReason: AppMigrationWait.Reason?
    var attempts = 0
    var nextAttempt: Date?
    var errorDomain: String?
    var errorCode: Int?
    var message: String?
    var notified: String?
    var updatedAt = Date()

    var key: String { "\(id)/\(scope)" }
}

final class AppMigrationStep: Sendable {
    let scopeKey: String
    private let store: AppMigrationStore
    private let current: Mutex<AppMigrationState>

    init(state: AppMigrationState, store: AppMigrationStore) {
        scopeKey = state.scope
        self.store = store
        current = Mutex(state)
    }

    var state: AppMigrationState { current.withLock { $0 } }

    func checkpoint<T: Decodable>(_ type: T.Type) throws -> T? {
        guard let data = state.checkpoint else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    func save<T: Encodable>(checkpoint: T, stage: String, completed: Int? = nil, total: Int? = nil) throws {
        let data = try JSONEncoder().encode(checkpoint)
        try current.withLock { state in
            var next = state
            next.checkpoint = data
            next.stage = stage
            next.completed = completed
            next.total = total
            next.updatedAt = Date()
            try store.save(next)
            state = next
        }
    }
}

struct AppMigrationStore: Sendable {
    let root: URL

    static let shared = AppMigrationStore(root: AppServices.dataRoot.appending(path: "AppMigrations"))

    func url(id: String, scope: String) -> URL {
        let name = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appending(path: id).appending(path: "\(name).json")
    }

    func state(id: String, scope: String) throws -> AppMigrationState? {
        let url = url(id: id, scope: scope)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let state = try JSONDecoder().decode(AppMigrationState.self, from: Data(contentsOf: url))
        guard state.id == id, state.scope == scope else { throw CocoaError(.fileReadCorruptFile) }
        return state
    }

    func save(_ state: AppMigrationState) throws {
        let url = url(id: state.id, scope: state.scope)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }
}
