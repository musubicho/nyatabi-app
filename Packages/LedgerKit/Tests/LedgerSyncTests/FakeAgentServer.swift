import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

final class FakeAgentConnection: AgentSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var inbox: [String] = []
    private var waiter: CheckedContinuation<String, Error>?
    private var closedWith: Error?
    private var log: [[String: Any]] = []
    let server: FakeAgentServer

    init(server: FakeAgentServer) { self.server = server }

    var sent: [[String: Any]] { lock.withLock { log } }

    func send(_ text: String) async throws {
        let frame = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        lock.withLock { log.append(frame) }
        server.respond(frame, on: self)
    }

    func receive() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                if let closedWith { return continuation.resume(throwing: closedWith) }
                if !inbox.isEmpty { return continuation.resume(returning: inbox.removeFirst()) }
                waiter = continuation
            }
        }
    }

    func push(_ frame: [String: Any]) {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: frame), as: UTF8.self)
        lock.withLock {
            if let waiter {
                self.waiter = nil
                waiter.resume(returning: text)
            } else {
                inbox.append(text)
            }
        }
    }

    func drop(_ error: Error = URLError(.networkConnectionLost)) {
        lock.withLock {
            guard closedWith == nil else { return }
            closedWith = error
            waiter?.resume(throwing: error)
            waiter = nil
        }
    }

    func close() { drop() }
}

final class FakeAgentServer: @unchecked Sendable {
    private let lock = NSLock()
    private var opened: [FakeAgentConnection] = []
    var script: (_ frame: [String: Any], _ connection: FakeAgentConnection) -> Void = { _, _ in }
    var refuse: Error?
    var dropOnConnect = false

    var connections: [FakeAgentConnection] { lock.withLock { opened } }

    func socket() -> AgentSocket {
        AgentSocket(staleAfter: .seconds(60)) { [self] in
            if let refuse { throw refuse }
            let connection = FakeAgentConnection(server: self)
            lock.withLock { opened.append(connection) }
            if dropOnConnect { connection.drop() }
            return connection
        }
    }

    func respond(_ frame: [String: Any], on connection: FakeAgentConnection) {
        lock.withLock { script }(frame, connection)
    }
}
