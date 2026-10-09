import Foundation
import AppDiagnostics

public protocol SyncTransport: Sendable {
    var messages: AsyncThrowingStream<SyncInbound, Error> { get }
    func connect() async throws
    func send(_ message: SyncOutbound) async throws
    func close()
}

public final class SyncSocket: SyncTransport, @unchecked Sendable {
    public let messages: AsyncThrowingStream<SyncInbound, Error>
    private let continuation: AsyncThrowingStream<SyncInbound, Error>.Continuation
    private let client: RelayClient
    private let silenceLimit: Duration
    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var token = ""
    private var trace: NetworkDiagnostics.Request?
    private var readLoop: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var lastFrame = ContinuousClock.now
    private var finished = false
    private var timeoutCause: Error?

    public init(client: RelayClient, silenceLimit: Duration = .seconds(45)) {
        self.client = client
        self.silenceLimit = silenceLimit
        (messages, continuation) = AsyncThrowingStream.makeStream()
    }

    public func connect() async throws {
        var request = try await client.socketRequest()
        request.timeoutInterval = 15
        let used = String(request.value(forHTTPHeaderField: "Authorization")?.dropFirst(7) ?? "")
        let connection = NetworkDiagnostics.Request("sync.socket", request: request)
        let task = client.session.webSocketTask(with: request)
        task.maximumMessageSize = 8 * 1024 * 1024
        lock.withLock {
            self.task = task
            token = used
            trace = connection
            lastFrame = .now
        }
        await NetworkDiagnostics.shared.record(connection, phase: "started")
        task.resume()
        do {
            try await withCheckedThrowingContinuation { (pong: CheckedContinuation<Void, Error>) in
                task.sendPing { error in
                    if let error { pong.resume(throwing: error) } else { pong.resume() }
                }
            }
        } catch {
            let mapped = map(error, task: task)
            await NetworkDiagnostics.shared.record(connection, phase: "failed", response: task.response, error: error)
            task.cancel(with: .goingAway, reason: nil)
            throw mapped ?? CancellationError()
        }
        await NetworkDiagnostics.shared.record(connection, phase: "headers", response: task.response)
        lock.withLock {
            readLoop = Task { [weak self] in await self?.read(task) }
            watchdog = Task { [weak self] in await self?.watch(task) }
        }
    }

    public func send(_ message: SyncOutbound) async throws {
        guard let task = lock.withLock({ self.task }) else { throw RelayError.offline }
        do {
            try await task.send(.string(try message.encoded()))
        } catch let error as URLError {
            throw map(error, task: task) ?? CancellationError()
        }
    }

    public func close() {
        let (task, tasks, connection) = lock.withLock { () -> (URLSessionWebSocketTask?, [Task<Void, Never>], NetworkDiagnostics.Request?) in
            finished = true
            return (self.task, [readLoop, watchdog].compactMap { $0 }, trace)
        }
        tasks.forEach { $0.cancel() }
        task?.cancel(with: .goingAway, reason: nil)
        continuation.finish()
        if let connection { Task { await NetworkDiagnostics.shared.record(connection, phase: "completed") } }
    }

    private func read(_ task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                lock.withLock { lastFrame = .now }
                let text: String? = switch message {
                case let .string(text): text
                case let .data(data): String(data: data, encoding: .utf8)
                @unknown default: nil
                }
                if let text, let inbound = try SyncInbound.decode(text) { continuation.yield(inbound) }
            } catch {
                await end(throwing: map(error, task: task), cause: error)
                return
            }
        }
    }

    private func watch(_ task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            let quiet = lock.withLock { ContinuousClock.now - lastFrame }
            if quiet >= silenceLimit {
                lock.withLock { timeoutCause = RelayError.network(URLError.timedOut.rawValue) }
                await end(throwing: RelayError.network(URLError.timedOut.rawValue), cause: URLError(.timedOut))
                return
            }
            try? await Task.sleep(for: silenceLimit - quiet)
        }
    }

    private func end(throwing error: Error?, cause: Error) async {
        let (already, connection, tasks, task, timeout) = lock.withLock { () -> (Bool, NetworkDiagnostics.Request?, [Task<Void, Never>], URLSessionWebSocketTask?, Error?) in
            defer { finished = true }
            return (finished, trace, [readLoop, watchdog].compactMap { $0 }, self.task, timeoutCause)
        }
        guard !already else { return }
        let error = timeout ?? error
        tasks.forEach { $0.cancel() }
        task?.cancel(with: .goingAway, reason: nil)
        if let connection { await NetworkDiagnostics.shared.record(connection, phase: "failed", error: cause) }
        if let error { continuation.finish(throwing: error) } else { continuation.finish() }
    }

    private func map(_ error: Error, task: URLSessionWebSocketTask) -> Error? {
        if (task.response as? HTTPURLResponse)?.statusCode == 401 {
            client.resetToken(ifStill: lock.withLock { token })
            return RelayError.unauthorized
        }
        if task.closeCode.rawValue == 4401 { return RelayError.identityLost }
        if let error = error as? URLError {
            if error.code == .cancelled { return nil }
            return error.code == .notConnectedToInternet ? RelayError.offline : RelayError.network(error.code.rawValue)
        }
        return error
    }
}
