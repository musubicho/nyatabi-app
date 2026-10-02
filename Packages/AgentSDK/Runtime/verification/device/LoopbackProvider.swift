import Foundation
import Network
import XCTest

/// Device-local deterministic provider. Only binds loopback; no model credentials or LAN access.
final class LoopbackProvider: @unchecked Sendable {
    private let queue = DispatchQueue(label: "agent-device-fixture")
    private let listener: NWListener
    private var clients: [UUID: HTTPClient] = [:]
    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }
    func start() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: "http://127.0.0.1:\(listener.port!.rawValue)")
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                let id = UUID()
                let client = HTTPClient(connection: connection, queue: queue) { [weak self] in self?.clients.removeValue(forKey: id) }
                clients[id] = client
                client.start()
            }
            listener.start(queue: queue)
        }
    }
    func close() {
        queue.async { [self] in
            listener.cancel()
            let active = Array(clients.values)
            for client in active { client.close() }
        }
    }
}

private final class HTTPClient: @unchecked Sendable {
    let connection: NWConnection
    let queue: DispatchQueue
    let onClose: @Sendable () -> Void
    var buffer = Data()
    init(connection: NWConnection, queue: DispatchQueue, onClose: @escaping @Sendable () -> Void) {
        self.connection = connection; self.queue = queue; self.onClose = onClose
    }
    func start() { connection.start(queue: queue); receive() }
    func close() { connection.cancel(); onClose() }
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, complete, error in
            if let data { buffer.append(data) }
            do {
                if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    let headers = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
                    let length = headers.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                        .flatMap { Int($0.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                    if buffer.count >= headerEnd.upperBound + length {
                        let body = buffer[headerEnd.upperBound..<(headerEnd.upperBound + length)]
                        try respond(headers: headers, body: body)
                        return
                    }
                }
                if complete || error != nil { close() } else { receive() }
            } catch { XCTFail("Fixture: \(error)"); close() }
        }
    }
    private func respond(headers: String, body: Data) throws {
        let request = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let messages = request["messages"] as! [[String: Any]]
        func text(_ message: [String: Any]) -> String {
            if let content = message["content"] as? String { return content }
            return (message["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
        }
        if messages.contains(where: { ["sdk-primary", "sdk-next-system"].contains(text($0)) }) {
            XCTAssertTrue(messages.contains { text($0) == "sdk-injected" })
            if messages.contains(where: { $0["role"] as? String == "tool" }) {
                XCTAssertTrue(messages.contains { text($0) == "sdk-next-system" })
                XCTAssertTrue(messages.contains { text($0).contains("overridden") })
            }
        }
        func chunk(_ delta: [String: Any], finish: String? = nil) throws -> String {
            let value: [String: Any] = ["id": "device-fixture", "choices": [["index": 0, "delta": delta, "finish_reason": finish as Any? ?? NSNull()]]]
            return "data: " + String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self) + "\n\n"
        }
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
        if headers.hasPrefix("POST /slow/") {
            let first = header + (try chunk(["content": "waiting\n<next/>\n"]))
            connection.send(content: Data(first.utf8), completion: .contentProcessed { _ in })
            queue.asyncAfter(deadline: .now() + 1) { [self] in
                let last = (try! chunk(["content": "LATE"])) + (try! chunk([:], finish: "stop")) + "data: [DONE]\n\n"
                send(last)
            }
        } else {
            let response: String
            if messages.contains(where: { $0["role"] as? String == "tool" }) {
                response = try chunk(["content": "東京，待确认。"], finish: "stop")
            } else {
                let args = #"{"merchant":"Device test","amount":"12.50","currency":"USD","payer":"me"}"#
                response = try chunk(["tool_calls": [["index": 0, "id": "call-1", "type": "function",
                    "function": ["name": "propose_expense", "arguments": args]]]], finish: "tool_calls")
            }
            send(header + response + "data: [DONE]\n\n")
        }
    }
    private func send(_ text: String) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { [self] _ in close() })
    }
}
