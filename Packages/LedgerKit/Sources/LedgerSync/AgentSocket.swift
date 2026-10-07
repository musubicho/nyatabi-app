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
    public var event: Event?
    public var result: Result?
    public var code: String?
    public var message: String?
    public var plan: String?
    public var resetsAt: Double?
    public var raw = Data()

    private enum CodingKeys: String, CodingKey {
        case type, requestId, event, result, code, message, plan, resetsAt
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

public actor AgentSocket {
    private struct Request {
        let json: String
        let continuation: AsyncThrowingStream<ServerFrame, Error>.Continuation
    }

    private let connect: @Sendable () async throws -> any AgentSocketConnection
    private let staleAfter: Duration
    private var connection: (any AgentSocketConnection)?
    private var loop: Task<Void, Never>?
    private var requests: [String: Request] = [:]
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
        await loop?.value
        connection = nil
    }

    public func ledgerForm(_ frame: Data) throws -> AsyncThrowingStream<ServerFrame, Error> {
        guard var object = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else { throw AgentSocketError.offline }
        let requestId = UUID().uuidString
        object["requestId"] = requestId
        let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: ServerFrame.self)
        guard !stopped else { continuation.finish(throwing: CancellationError()); return stream }
        requests[requestId] = Request(json: json, continuation: continuation)
        if let connection { Task { try? await connection.send(json) } }
        ensureLoop()
        return stream
    }

    private func send(_ frame: [String: any Sendable]) {
        guard let connection, let data = try? JSONSerialization.data(withJSONObject: frame) else { return }
        let text = String(decoding: data, as: UTF8.self)
        Task { try? await connection.send(text) }
    }

    private func ensureLoop() {
        guard loop == nil, !stopped else { return }
        loop = Task { await run() }
    }

    private func run() async {
        var fatal: Error = AgentSocketError.offline
        do {
            let opened = try await connect()
            guard !stopped, !Task.isCancelled else { opened.close(); loop = nil; return }
            connection = opened
            lastReceived = .now
            for request in requests.values { try await opened.send(request.json) }
            let watchdog = Task { [staleAfter] in
                while !Task.isCancelled {
                    try await Task.sleep(for: staleAfter / 3)
                    if await self.isStale(staleAfter) { opened.close(); return }
                }
            }
            defer { watchdog.cancel() }
            while !requests.isEmpty {
                receive(try await opened.receive())
            }
        } catch {
            fatal = error is AgentSocketError ? error : AgentSocketError.offline
        }
        connection?.close()
        connection = nil
        failAll(fatal)
        loop = nil
    }

    private func isStale(_ limit: Duration) -> Bool {
        ContinuousClock.now - lastReceived > limit
    }

    private func failAll(_ error: Error) {
        for request in requests.values { request.continuation.finish(throwing: error) }
        requests.removeAll()
    }

    private func receive(_ text: String) {
        lastReceived = .now
        let data = Data(text.utf8)
        guard var frame = try? JSONDecoder().decode(ServerFrame.self, from: data) else { return }
        frame.raw = data
        if frame.type == "ping" { return send(["type": "pong"]) }
        guard let requestId = frame.requestId, let request = requests[requestId] else { return }
        if frame.type == "error" {
            requests[requestId] = nil
            return request.continuation.finish(throwing: AgentSocketError.server(code: frame.code ?? "internal", message: frame.message ?? "",
                                                                                 plan: frame.plan, resetsAt: frame.resetsAt))
        }
        request.continuation.yield(frame)
        if frame.type == "ledgerForm.settled" {
            requests[requestId] = nil
            request.continuation.finish()
        }
    }
}
