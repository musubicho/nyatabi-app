import Foundation
import LedgerDomain
import Synchronization

public struct SpokenExpenseJob: Codable, Hashable, Sendable {
    public enum State: Codable, Hashable, Sendable {
        case pending
        case saved(reply: String)
        case failed(reason: String)
    }

    public var id: EntityID
    public var ledgerId: EntityID
    public var text: String
    public var createdAt: Date
    public var timeZone: String
    public var state: State = .pending

    public init(id: EntityID, ledgerId: EntityID, text: String, createdAt: Date, timeZone: String) {
        self.id = id
        self.ledgerId = ledgerId
        self.text = text
        self.createdAt = createdAt
        self.timeZone = timeZone
    }

    public static let cardLifetime: TimeInterval = 45
    private static let cutOffCodes = Set([URLError.Code.networkConnectionLost, .cancelled, .backgroundSessionWasDisconnected].map(\.rawValue))
    private static let cutOffFailures: Set<String> = ["interrupted", "aborted", "backgroundStopped", "backgroundStoppedLocal"]

    public static func interrupted(by error: any Error, failureCode: String?) -> Bool {
        if error is CancellationError { return true }
        if let url = error as? URLError, cutOffCodes.contains(url.code.rawValue) { return true }
        if let network = error as? NetworkFailure, cutOffCodes.contains(network.code) { return true }
        guard let failureCode else { return false }
        if cutOffFailures.contains(failureCode) { return true }
        guard let range = failureCode.range(of: "transportError:"),
              let code = Int(failureCode[range.upperBound...].prefix(while: { $0 == "-" || $0.isNumber })) else { return false }
        return cutOffCodes.contains(code)
    }

    // A Siri card is gone by now; past this the result has to reach the user as a notification.
    public func notifies(_ state: State, resumed: Bool, now: Date) -> Bool {
        guard state != .pending else { return false }
        return resumed || now.timeIntervalSince(createdAt) > Self.cardLifetime
    }
}

public final class SpokenExpenseQueue: Sendable {
    private let directory: URL
    private let lock = Mutex(())

    public init(directory: URL) {
        self.directory = directory
    }

    public func add(_ job: SpokenExpenseJob) throws {
        try lock.withLock { _ in try write(job) }
    }

    public func job(_ id: EntityID) -> SpokenExpenseJob? {
        lock.withLock { _ in read(file(id)) }
    }

    public func pending() -> [SpokenExpenseJob] {
        lock.withLock { _ in all().filter { $0.state == .pending }.sorted { $0.createdAt < $1.createdAt } }
    }

    public func update(_ id: EntityID, state: SpokenExpenseJob.State) throws {
        try lock.withLock { _ in
            guard var job = read(file(id)) else { return }
            job.state = state
            try write(job)
        }
    }

    public func prune(before date: Date) {
        lock.withLock { _ in
            for job in all() where job.state != .pending && job.createdAt < date {
                try? FileManager.default.removeItem(at: file(job.id))
            }
        }
    }

    private func file(_ id: EntityID) -> URL { directory.appending(path: "\(id.description).json") }

    private func read(_ url: URL) -> SpokenExpenseJob? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SpokenExpenseJob.self, from: data)
    }

    private func write(_ job: SpokenExpenseJob) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(job).write(to: file(job.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func all() -> [SpokenExpenseJob] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap(read)
    }
}
