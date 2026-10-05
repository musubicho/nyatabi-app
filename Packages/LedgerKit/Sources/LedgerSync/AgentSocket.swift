import Foundation
import LedgerDomain

public struct ServerFrame: Decodable, Sendable {
    public struct Event: Decodable, Sendable {
        public var type: String
        public var messageId: String?
        public var index: Int?
        public var text: String?
        public var name: String?
        public var entry: Entry?
        public var toolCallId: String?
        public var actorId: String?
        public var expiresAt: Double?
    }

    public struct Entry: Decodable, Sendable {
        public var id: String
    }

    public struct Result: Decodable, Sendable {
        public var status: String
        public var error: String?
    }

    public var type: String
    public var requestId: String?
    public var runId: EntityID?
    public var userMessageId: EntityID?
    public var seq: Int?
    public var event: Event?
    public var result: Result?
    public var supersededBy: EntityID?
    public var code: String?
    public var message: String?
    public var plan: String?
    public var resetsAt: Double?
    public var conversationId: EntityID?
    public var raw = Data()

    private enum CodingKeys: String, CodingKey {
        case type, requestId, runId, userMessageId, seq, event, result, supersededBy, code, message, plan, resetsAt, conversationId
    }
}

public enum AgentSocketError: Error, Equatable, Sendable, LocalizedError {
    case server(code: String, message: String, plan: String?, resetsAt: Double?)
    case closed(Int)
    case offline

    public var errorDescription: String? {
        switch self {
        case .server(let code, let message, let plan, let resetsAt):
            if code == "imageQuotaExceeded" || code == "quotaExceeded" {
                let label = code == "imageQuotaExceeded" ? (plan == "pro" ? String(localized: "Photo recognitions for this period are used up", bundle: .module) : String(localized: "Today's free photo recognitions are used up", bundle: .module)) : String(localized: "AI quota for this period is used up", bundle: .module)
                let reset = resetsAt.map { Date(timeIntervalSince1970: $0 / 1000).formatted(.dateTime.month().day().hour().minute()) }
                return reset.map { String(localized: "\(label). Resets \($0). You can still record expenses manually.", bundle: .module) } ?? label
            }
            return message.isEmpty ? code : message
        case .closed(4401): return String(localized: "Sign-in expired. Please sign in again.", bundle: .module)
        case .closed: return String(localized: "AI is temporarily unavailable", bundle: .module)
        case .offline: return String(localized: "No network connection. Connect and try again.", bundle: .module)
        }
    }
}

public protocol AgentSocketConnection: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> String
    func close()
}

public final class URLSessionAgentConnection: AgentSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(request: URLRequest, session: URLSession = .shared) {
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 32 * 1024 * 1024
        task.resume()
    }

    public func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    public func receive() async throws -> String {
        do {
            switch try await task.receive() {
            case .string(let text): return text
            case .data(let data): return String(decoding: data, as: UTF8.self)
            @unknown default: return ""
            }
        } catch {
            let code = task.closeCode.rawValue
            if code >= 4000 { throw AgentSocketError.closed(code) }
            throw error
        }
    }

    public func close() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

/// One socket shared by every cloud chat. Runs are resubscribed from their last seq after a reconnect;
/// turn.start frames are resent because the server recognizes the message id it already started.
public actor AgentSocket {
    private struct Watch {
        var lastSeq: Int
        let continuation: AsyncStream<ServerFrame>.Continuation
    }

    private enum Waiter {
        case run(CheckedContinuation<(ServerFrame, AsyncStream<ServerFrame>), Error>)
        case stream(AsyncThrowingStream<ServerFrame, Error>.Continuation)
        case reply(CheckedContinuation<ServerFrame, Error>)
    }

    private struct Request {
        let json: String
        let resendable: Bool
        let waiter: Waiter
    }

    private let connect: @Sendable () async throws -> any AgentSocketConnection
    private let staleAfter: Duration
    private var connection: (any AgentSocketConnection)?
    private var loop: Task<Void, Never>?
    private var requests: [String: Request] = [:]
    private var runs: [EntityID: Watch] = [:]
    private var observers: [UUID: AsyncStream<Bool>.Continuation] = [:]
    private var changeObservers: [UUID: AsyncStream<EntityID>.Continuation] = [:]
    private var isLive = false
    private var lastReceived = ContinuousClock.now
    private var stopped = false

    public init(staleAfter: Duration = .seconds(45), connect: @escaping @Sendable () async throws -> any AgentSocketConnection) {
        self.connect = connect
        self.staleAfter = staleAfter
    }

    public var isConnected: Bool { connection != nil }

    public func shutdown() async {
        stopped = true
        loop?.cancel()
        connection?.close()
        failAll(CancellationError())
        for watch in runs.values { watch.continuation.finish() }
        runs.removeAll()
        for observer in observers.values { observer.finish() }
        observers.removeAll()
        for observer in changeObservers.values { observer.finish() }
        changeObservers.removeAll()
        await loop?.value
        connection = nil
    }

    public func rpc(runId: String, actorId: String, operation: String, epoch: Int? = nil, seq: Int? = nil,
                    input: Data? = nil, resendable: Bool = true) async throws -> Data {
        let requestId = UUID().uuidString
        var frame: [String: Any] = ["type": "run.rpc", "requestId": requestId, "runId": runId, "actorId": actorId, "operation": operation]
        if let epoch { frame["epoch"] = epoch }
        if let seq { frame["seq"] = seq }
        if let input { frame["input"] = try JSONSerialization.jsonObject(with: input, options: [.fragmentsAllowed]) }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: frame), as: UTF8.self)
        let response: ServerFrame = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                register(requestId, Request(json: json, resendable: resendable, waiter: .reply(continuation)))
            }
        } onCancel: {
            Task { await self.abandon(requestId: requestId) }
        }
        let object = try JSONSerialization.jsonObject(with: response.raw) as? [String: Any]
        return try JSONSerialization.data(withJSONObject: object?["value"] ?? NSNull(), options: [.fragmentsAllowed, .sortedKeys])
    }

    public func connectionStates() -> AsyncStream<Bool> {
        let (stream, continuation) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        guard !stopped else { continuation.finish(); return stream }
        let id = UUID()
        observers[id] = continuation
        continuation.yield(isLive)
        continuation.onTermination = { _ in Task { await self.removeObserver(id) } }
        return stream
    }

    public func conversationChanges() -> AsyncStream<EntityID> {
        let (stream, continuation) = AsyncStream.makeStream(of: EntityID.self)
        guard !stopped else { continuation.finish(); return stream }
        let id = UUID()
        changeObservers[id] = continuation
        continuation.onTermination = { _ in Task { await self.removeChangeObserver(id) } }
        return stream
    }

    private func removeChangeObserver(_ id: UUID) {
        changeObservers[id] = nil
    }

    public func startRun(_ frame: [String: any Sendable], requestId: String = UUID().uuidString,
                         resendable: Bool) async throws -> (started: ServerFrame, frames: AsyncStream<ServerFrame>) {
        let json = try Self.encode(frame, requestId: requestId)
        return try await withCheckedThrowingContinuation { continuation in
            register(requestId, Request(json: json, resendable: resendable, waiter: .run(continuation)))
        }
    }

    public func ledgerForm(_ frame: Data) throws -> AsyncThrowingStream<ServerFrame, Error> {
        guard var object = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else { throw AgentSocketError.offline }
        let requestId = UUID().uuidString
        object["requestId"] = requestId
        let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: ServerFrame.self)
        register(requestId, Request(json: json, resendable: false, waiter: .stream(continuation)))
        return stream
    }

    public func subscribe(runId: EntityID, after: Int) -> AsyncStream<ServerFrame> {
        let stream = watch(runId, after: after)
        send(["type": "run.subscribe", "requestId": "subscribe:\(runId.description)", "runId": runId.description, "after": after])
        ensureLoop()
        return stream
    }

    public func cancel(runId: EntityID) {
        send(["type": "run.cancel", "runId": runId.description])
    }

    public func respondLocation(runId: EntityID, toolCallId: String, actorId: EntityID, location: UserLocationContext) {
        send(["type": "location.result", "runId": runId.description, "toolCallId": toolCallId,
              "actorId": actorId.description, "location": location.socketValue])
    }

    public func abandon(requestId: String) {
        guard let request = requests.removeValue(forKey: requestId) else { return }
        fail(request.waiter, CancellationError())
    }

    public func unwatch(runId: EntityID) {
        runs.removeValue(forKey: runId)?.continuation.finish()
    }

    private func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func register(_ requestId: String, _ request: Request) {
        guard !stopped else { fail(request.waiter, CancellationError()); return }
        requests[requestId] = request
        if let connection { Task { try? await connection.send(request.json) } }
        ensureLoop()
    }

    private func watch(_ runId: EntityID, after: Int) -> AsyncStream<ServerFrame> {
        runs.removeValue(forKey: runId)?.continuation.finish()
        let (stream, continuation) = AsyncStream.makeStream(of: ServerFrame.self)
        runs[runId] = Watch(lastSeq: after, continuation: continuation)
        return stream
    }

    private func send(_ frame: [String: any Sendable]) {
        guard let connection, let data = try? JSONSerialization.data(withJSONObject: frame) else { return }
        let text = String(decoding: data, as: UTF8.self)
        Task { try? await connection.send(text) }
    }

    private static func encode(_ frame: [String: any Sendable], requestId: String) throws -> String {
        var frame = frame
        frame["requestId"] = requestId
        return String(decoding: try JSONSerialization.data(withJSONObject: frame), as: UTF8.self)
    }

    private func ensureLoop() {
        guard loop == nil, !stopped else { return }
        loop = Task { await run() }
    }

    private func setLive(_ value: Bool) {
        guard isLive != value else { return }
        isLive = value
        for observer in observers.values { observer.yield(value) }
    }

    private func run() async {
        var delay = 1
        while !Task.isCancelled {
            var fatal: AgentSocketError?
            do {
                let opened = try await connect()
                guard !stopped, !Task.isCancelled else { opened.close(); break }
                connection = opened
                lastReceived = .now
                for (runId, watch) in runs {
                    send(["type": "run.subscribe", "requestId": "subscribe:\(runId.description)", "runId": runId.description, "after": watch.lastSeq])
                }
                for request in requests.values { try await opened.send(request.json) }
                let watchdog = Task { [staleAfter] in
                    while !Task.isCancelled {
                        try await Task.sleep(for: staleAfter / 3)
                        if await self.isStale(staleAfter) { opened.close(); return }
                    }
                }
                defer { watchdog.cancel() }
                while true {
                    let text = try await opened.receive()
                    delay = 1
                    setLive(true)
                    receive(text)
                }
            } catch let error as AgentSocketError {
                fatal = error
            } catch {}
            connection?.close()
            connection = nil
            setLive(false)
            if let fatal {
                failAll(fatal)
                loop = nil
                return
            }
            for (id, request) in requests where !request.resendable {
                requests[id] = nil
                fail(request.waiter, AgentSocketError.offline)
            }
            if requests.isEmpty && runs.isEmpty {
                loop = nil
                return
            }
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 30)
        }
        loop = nil
    }

    private func isStale(_ limit: Duration) -> Bool {
        ContinuousClock.now - lastReceived > limit
    }

    private func failAll(_ error: Error) {
        for request in requests.values { fail(request.waiter, error) }
        requests.removeAll()
        for watch in runs.values { watch.continuation.finish() }
        runs.removeAll()
    }

    private func fail(_ waiter: Waiter, _ error: Error) {
        switch waiter {
        case .run(let continuation): continuation.resume(throwing: error)
        case .stream(let continuation): continuation.finish(throwing: error)
        case .reply(let continuation): continuation.resume(throwing: error)
        }
    }

    private func receive(_ text: String) {
        lastReceived = .now
        let data = Data(text.utf8)
        guard var frame = try? JSONDecoder().decode(ServerFrame.self, from: data) else { return }
        frame.raw = data
        if frame.type == "ping" { return send(["type": "pong"]) }
        if frame.type == "conversation.changed", let conversationId = frame.conversationId {
            for observer in changeObservers.values { observer.yield(conversationId) }
            return
        }
        if let requestId = frame.requestId, requestId.hasPrefix("subscribe:"), frame.type == "error" {
            if let runId = EntityID(String(requestId.dropFirst("subscribe:".count))) { unwatch(runId: runId) }
            return
        }
        if let requestId = frame.requestId, let request = requests[requestId] {
            return answer(requestId, request, frame)
        }
        guard let runId = frame.runId, var watch = runs[runId] else { return }
        if frame.type == "run.settled" {
            watch.continuation.yield(frame)
            unwatch(runId: runId)
        } else if frame.type == "run.state" {
            watch.continuation.yield(frame)
        } else if frame.type == "run.event", let seq = frame.seq, seq > watch.lastSeq || frame.event?.type == "location_request" {
            watch.lastSeq = max(watch.lastSeq, seq)
            runs[runId] = watch
            watch.continuation.yield(frame)
        }
    }

    private func answer(_ requestId: String, _ request: Request, _ frame: ServerFrame) {
        let error = frame.type == "error"
            ? AgentSocketError.server(code: frame.code ?? "internal", message: frame.message ?? "", plan: frame.plan, resetsAt: frame.resetsAt) : nil
        switch request.waiter {
        case .reply(let continuation):
            requests[requestId] = nil
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume(returning: frame) }
        case .run(let continuation):
            requests[requestId] = nil
            if let error { return continuation.resume(throwing: error) }
            guard frame.type == "turn.started", let runId = frame.runId else {
                return continuation.resume(throwing: AgentSocketError.server(code: "invalid", message: frame.type, plan: nil, resetsAt: nil))
            }
            continuation.resume(returning: (frame, watch(runId, after: 0)))
        case .stream(let continuation):
            if let error {
                requests[requestId] = nil
                return continuation.finish(throwing: error)
            }
            continuation.yield(frame)
            if frame.type == "ledgerForm.settled" {
                requests[requestId] = nil
                continuation.finish()
            }
        }
    }
}
