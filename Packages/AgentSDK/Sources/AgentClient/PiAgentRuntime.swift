#if canImport(AppDiagnostics)
import AppDiagnostics
#endif
import Foundation
import CryptoKit
import JavaScriptCore

// One runtime per conversation. The handler returns JSON and must commit checkpoints/tools before returning.
// Bundle.module loads agent.js produced from Runtime/src in this package before it builds.
final class PiAgentRuntime: Sendable {
    typealias Handler = @Sendable (_ operation: String, _ payloadJSON: String) async throws -> String
    private let worker: PiRuntimeWorker

    init(configurationJSON: String, scriptURL: URL? = nil, authorizeHTTPRequest: (@Sendable () async throws -> Void)? = nil,
         channel: (any ModelRelayChannel)? = nil, handler: @escaping Handler) throws {
        #if SWIFT_PACKAGE
        let bundledScript = Bundle.module.url(forResource: "agent", withExtension: "js")
        #else
        let bundledScript: URL? = nil // In-module transport probes provide their own script.
        #endif
        guard let scriptURL = scriptURL ?? bundledScript else {
            throw PiRuntimeError(.missingScript, "Agent runtime package resource is missing")
        }
        worker = try PiRuntimeWorker(configurationJSON: configurationJSON, scriptURL: scriptURL, authorizeHTTPRequest: authorizeHTTPRequest, channel: channel,
                                     handler: handler)
    }

    // nil input continues a restored transcript. A new input contains { id, message: { role, content, timestamp } }.
    func run(id: String, inputJSON: String? = nil) async throws -> String {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await worker.run(id: id, input: inputJSON ?? "")
        } onCancel: {
            worker.abort(id: id, pending: true)
        }
    }

    func abort(id: String) { worker.abort(id: id) }
    // Asks the harness to answer one host call from a run_code script; it replies through the "codeReply" operation.
    func codeCall(run: Int, call: Int, name: String, arguments: String) { worker.codeCall(run: run, call: call, name: name, arguments: arguments) }
    func close() { worker.close() }
    deinit { worker.close() }
}

private struct PiRuntimeError: LocalizedError, CustomNSError {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    enum Reason: Int {
        case missingScript = 1, insecureProvider, noContext, bootstrap, invokeClosed, javaScript, runClosed, busy
        case invalidRequest, invalidHeader, invalidResponse, closing, disallowedOrigin, disallowedMethod, invalidHeaders
    }

    let reason: Reason
    let message: String

    init(_ reason: Reason, _ message: String) {
        self.reason = reason
        self.message = message
    }

    static var errorDomain: String { "AgentClient.PiRuntimeError" }
    var errorCode: Int { reason.rawValue }
    var errorDescription: String? { message }
}

private func jsonString(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]), as: UTF8.self)
}

private func origin(_ url: URL) -> String {
    let scheme = url.scheme?.lowercased() ?? ""
    return "\(scheme)://\(url.host?.lowercased() ?? ""):\(url.port ?? (scheme == "https" ? 443 : 80))"
}

private final class PiRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    let allowedOrigin: String
    init(url: URL) { allowedOrigin = origin(url) }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url.map { origin($0) == allowedOrigin } == true ? request : nil)
    }
}

// Mutable state, including every JSValue, is confined to queue. Network/host tasks only send serialized replies.
// The relay sends headers as soon as it accepts a request, before it calls the model, so silence after the whole body is sent means the server is down.
private final class ResponseDeadline: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let seconds: TimeInterval = 15
    private let lock = NSLock()
    private var timer: DispatchWorkItem?
    private var expired = false

    var didExpire: Bool { lock.withLock { expired } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesSent == totalBytesExpectedToSend else { return }
        let item = DispatchWorkItem { [weak self, weak task] in
            self?.lock.withLock { self?.expired = true }
            task?.cancel()
        }
        lock.withLock {
            timer?.cancel()
            timer = item
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.seconds, execute: item)
    }

    func disarm() {
        lock.withLock {
            timer?.cancel()
            timer = nil
        }
    }
}

private final class PiRuntimeWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.innei.musubicho.pi-jsc", qos: .userInitiated)
    private let handler: PiAgentRuntime.Handler
    private let allowedOrigin: String
    private let authorizeHTTPRequest: (@Sendable () async throws -> Void)?
    private let channel: (any ModelRelayChannel)?
    private let relayURL: URL?
    private let session: URLSession
    private let awaitsRelayHeaders: Bool
    private var context: JSContext?
    private var runtime: JSValue?
    private var closed = false
    private var currentRun: (id: String, continuation: CheckedContinuation<String, any Error>)?
    private var cancelledRuns = Set<String>()
    private var calls: [Int: Task<Void, Never>] = [:]
    private var requests: [Int: Task<Void, Never>] = [:]
    private var credits: [Int: CheckedContinuation<Void, any Error>] = [:]
    private var suspended: [Int: URLSessionDataTask] = [:]
    private var timers: [Int: DispatchWorkItem] = [:]

    init(configurationJSON: String, scriptURL: URL, authorizeHTTPRequest: (@Sendable () async throws -> Void)?, channel: (any ModelRelayChannel)?,
         handler: @escaping PiAgentRuntime.Handler) throws {
        self.handler = handler
        self.authorizeHTTPRequest = authorizeHTTPRequest
        self.channel = channel
        #if DEBUG
        // Physical-device development uses the configured LAN relay. Provider URLs still require HTTPS.
        let debugRelay = (try? JSONSerialization.jsonObject(with: Data(configurationJSON.utf8)) as? [String: Any])?["relay"] != nil
        #else
        let debugRelay = false
        #endif
        guard let data = configurationJSON.data(using: .utf8),
              let config = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = config["model"] as? [String: Any], let base = (config["relay"] as? [String: Any])?["url"] as? String ?? model["baseUrl"] as? String,
              let url = URL(string: base), let host = url.host,
              url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && (debugRelay || ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host))) else {
            throw PiRuntimeError(.insecureProvider, "Provider requires HTTPS (HTTP is allowed only for loopback tests)")
        }
        allowedOrigin = origin(url)
        awaitsRelayHeaders = config["relay"] != nil
        relayURL = ((config["relay"] as? [String: Any])?["url"] as? String).flatMap(URL.init(string:))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        session = URLSession(configuration: configuration, delegate: PiRedirectPolicy(url: url), delegateQueue: nil)
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        try queue.sync {
            do {
                try install(script: script, source: scriptURL)
                _ = try invoke("configure", [configurationJSON])
            } catch {
                shutdown(error)
                throw error
            }
        }
    }

    private func install(script: String, source: URL) throws {
        guard let js = JSContext() else { throw PiRuntimeError(.noContext, "Cannot create JavaScriptCore context") }
        context = js
        let call: @convention(block) (Int, String, String) -> Void = { [weak self] id, operation, payload in
            self?.startCall(id, operation: operation, payload: payload)
        }
        let cancelCall: @convention(block) (Int) -> Void = { [weak self] id in self?.calls.removeValue(forKey: id)?.cancel() }
        let fetch: @convention(block) (Int, String) -> Void = { [weak self] id, payload in self?.startHTTP(id, payload: payload) }
        let cancelHTTP: @convention(block) (Int) -> Void = { [weak self] id in self?.cancelHTTP(id) }
        let resumeHTTP: @convention(block) (Int) -> Void = { [weak self] id in
            self?.suspended.removeValue(forKey: id)?.resume()
            self?.credits.removeValue(forKey: id)?.resume()
        }
        let timer: @convention(block) (Int, Double) -> Void = { [weak self] id, milliseconds in
            guard let self else { return }
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.closed else { return }
                self.timers.removeValue(forKey: id)
                self.notify("fireTimer", [id])
            }
            self.timers[id] = item
            self.queue.asyncAfter(deadline: .now() + min(max(milliseconds, 0), 2_147_483_647) / 1000, execute: item)
        }
        let clearTimer: @convention(block) (Int) -> Void = { [weak self] id in self?.timers.removeValue(forKey: id)?.cancel() }
        let encode: @convention(block) (String) -> [NSNumber] = { $0.utf8.map { NSNumber(value: $0) } }
        let sha256: @convention(block) (String) -> String = { text in
            SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let decode: @convention(block) ([NSNumber], Bool) -> String? = { numbers, fatal in
            let bytes = numbers.map(\.uint8Value)
            return fatal ? String(bytes: bytes, encoding: .utf8) : String(decoding: bytes, as: UTF8.self)
        }
        let finish: @convention(block) (String, String) -> Void = { [weak self] id, json in
            guard let self, self.currentRun?.id == id else { return }
            let continuation = self.currentRun?.continuation
            self.currentRun = nil
            continuation?.resume(returning: json)
        }
        for (name, block) in [
            ("nativeCall", call as Any), ("nativeCancelCall", cancelCall as Any),
            ("nativeFetch", fetch as Any), ("nativeCancelHTTP", cancelHTTP as Any), ("nativeResumeHTTP", resumeHTTP as Any),
            ("nativeTimer", timer as Any), ("nativeClearTimer", clearTimer as Any),
            ("nativeSHA256", sha256 as Any), ("nativeEncode", encode as Any), ("nativeDecode", decode as Any), ("nativeFinish", finish as Any),
        ] { js.setObject(block, forKeyedSubscript: name as NSString) }
        js.evaluateScript(script, withSourceURL: source)
        if let exception = js.exception { throw PiRuntimeError(.bootstrap, exception.toString() ?? "JS bootstrap failed") }
        runtime = js.objectForKeyedSubscript("NyatabiAgent")
    }

    private func invoke(_ method: String, _ arguments: [Any]) throws -> JSValue? {
        guard !closed, let context, let runtime else { throw PiRuntimeError(.invokeClosed, "Runtime closed") }
        context.exception = nil
        let result = runtime.invokeMethod(method, withArguments: arguments)
        if let exception = context.exception { throw PiRuntimeError(.javaScript, exception.toString() ?? "JavaScript error") }
        return result
    }

    private func notify(_ method: String, _ arguments: [Any]) {
        guard !closed else { return }
        do { _ = try invoke(method, arguments) } catch { shutdown(error) }
    }

    func run(id: String, input: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !closed else { continuation.resume(throwing: PiRuntimeError(.runClosed, "Runtime closed")); return }
                guard currentRun == nil else { continuation.resume(throwing: PiRuntimeError(.busy, "Conversation already running")); return }
                guard cancelledRuns.remove(id) == nil else { continuation.resume(throwing: CancellationError()); return }
                currentRun = (id, continuation)
                do { _ = try invoke("run", [id, input]) }
                catch { currentRun = nil; continuation.resume(throwing: error) }
            }
        }
    }

    func codeCall(run: Int, call: Int, name: String, arguments: String) {
        queue.async { [self] in notify("codeCall", [run, call, name, arguments]) }
    }

    func abort(id: String, pending: Bool = false) {
        queue.async { [self] in
            guard !closed else { return }
            if currentRun?.id == id { notify("abort", [id]) }
            else if pending { cancelledRuns.insert(id) }
        }
    }

    private func startCall(_ id: Int, operation: String, payload: String) {
        guard !closed else { return }
        let handler = handler
        calls[id] = Task { [weak self] in
            let success: Bool
            let json: String
            do {
                json = try await handler(operation, payload)
                success = true
            } catch {
                json = (try? jsonString(error.localizedDescription)) ?? "\"Host operation failed\""
                success = false
            }
            self?.queue.async { [weak self] in
                guard let self, self.calls.removeValue(forKey: id) != nil else { return }
                self.notify("settle", [id, success, json])
            }
        }
    }

    private func startHTTP(_ id: Int, payload: String) {
        do {
            let invalid = "Invalid native HTTP request"
            guard let data = payload.data(using: .utf8), let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let address = object["url"] as? String, let url = URL(string: address) else { throw PiRuntimeError(.invalidRequest, invalid) }
            guard origin(url) == allowedOrigin, url.user == nil, url.password == nil else { throw PiRuntimeError(.disallowedOrigin, invalid) }
            guard let method = object["method"] as? String, ["GET", "POST"].contains(method.uppercased()) else { throw PiRuntimeError(.disallowedMethod, invalid) }
            guard let headers = object["headers"] as? [String: String] else { throw PiRuntimeError(.invalidHeaders, invalid) }
            var request = URLRequest(url: url)
            request.httpMethod = method.uppercased()
            request.httpBody = (object["body"] as? String)?.data(using: .utf8)
            for (name, value) in headers {
                guard !name.contains(where: { $0.isNewline }), !value.contains(where: { $0.isNewline }) else {
                    throw PiRuntimeError(.invalidHeader, "Invalid HTTP header")
                }
                request.setValue(value, forHTTPHeaderField: name)
            }
            if let channel, url == relayURL {
                return startChannel(id, channel: channel, body: request.httpBody ?? Data(), address: address)
            }
            let requestToSend = request
            let deadline = awaitsRelayHeaders ? ResponseDeadline() : nil
            let trace = NetworkDiagnostics.Request("chat.stream", request: requestToSend, operationID: currentRun?.id)
            requests[id] = Task { [weak self, session, authorizeHTTPRequest] in
                await NetworkDiagnostics.shared.record(trace, phase: "started")
                do {
                    try await authorizeHTTPRequest?()
                    try Task.checkCancellation()
                    let started: (URLSession.AsyncBytes, URLResponse)
                    do {
                        started = try await session.bytes(for: requestToSend, delegate: deadline)
                    } catch {
                        if deadline?.didExpire == true { throw URLError(.timedOut) }
                        throw error
                    }
                    deadline?.disarm()
                    let (bytes, response) = started
                    await NetworkDiagnostics.shared.record(trace, phase: "headers", response: response)
                    guard let http = response as? HTTPURLResponse else { throw PiRuntimeError(.invalidResponse, "Invalid HTTP response") }
                    let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, entry in
                        result[String(describing: entry.key)] = String(describing: entry.value)
                    }
                    try await self?.deliverHTTP(id, kind: "headers", json: jsonString([
                        "status": http.statusCode, "headers": headers, "url": http.url?.absoluteString ?? address,
                    ]))
                    var chunk: [UInt8] = []
                    for try await byte in bytes {
                        try Task.checkCancellation()
                        chunk.append(byte)
                        if byte == 10 || chunk.count >= 16 * 1024 {
                            try await self?.deliverHTTP(id, kind: "chunk", json: jsonString(chunk), task: bytes.task)
                            chunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !chunk.isEmpty { try await self?.deliverHTTP(id, kind: "chunk", json: jsonString(chunk), task: bytes.task) }
                    try await self?.deliverHTTP(id, kind: "end", json: "null")
                    await NetworkDiagnostics.shared.record(trace, phase: "completed", response: response)
                } catch {
                    await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
                    // Keep the existing retry classifier's text; the suffix preserves the cause for presentation.
                    let message = (error as? URLError).map {
                        "\(deadline?.didExpire == true ? "serverNoResponse" : $0.localizedDescription) [transportError:\($0.code.rawValue)]"
                    } ?? error.localizedDescription
                    try? await self?.deliverHTTP(id, kind: "error", json: (try? jsonString(message)) ?? "\"Network error\"")
                }
                self?.queue.async { [weak self] in self?.requests.removeValue(forKey: id) }
            }
        } catch {
            let trace = NetworkDiagnostics.Request("agent.http.rejected", operationID: currentRun?.id)
            Task { await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error) }
            notify("receiveHTTP", [id, "error", (try? jsonString(error.localizedDescription)) ?? "\"Invalid HTTP request\""])
        }
    }

    private func startChannel(_ id: Int, channel: any ModelRelayChannel, body: Data, address: String) {
        let trace = NetworkDiagnostics.Request("chat.stream", operationID: currentRun?.id)
        requests[id] = Task { [weak self, authorizeHTTPRequest] in
            await NetworkDiagnostics.shared.record(trace, phase: "started")
            do {
                try await authorizeHTTPRequest?()
                try Task.checkCancellation()
                let response = try await channel.open(body)
                await NetworkDiagnostics.shared.record(trace, phase: "headers")
                let type = response.status == 200 ? "text/event-stream" : "application/json"
                try await self?.deliverHTTP(id, kind: "headers", json: jsonString(["status": response.status, "headers": ["content-type": type], "url": address]))
                for try await chunk in response.chunks {
                    for start in stride(from: 0, to: chunk.count, by: 16 * 1024) {
                        try Task.checkCancellation()
                        let piece = chunk[chunk.index(chunk.startIndex, offsetBy: start)..<chunk.index(chunk.startIndex, offsetBy: min(start + 16 * 1024, chunk.count))]
                        try await self?.deliverHTTP(id, kind: "chunk", json: jsonString(Array(piece)))
                    }
                }
                try await self?.deliverHTTP(id, kind: "end", json: "null")
                await NetworkDiagnostics.shared.record(trace, phase: "completed")
            } catch {
                await NetworkDiagnostics.shared.record(trace, phase: "failed", error: error)
                let message = (error as? URLError).map {
                    "\($0.code == .timedOut ? "serverNoResponse" : $0.localizedDescription) [transportError:\($0.code.rawValue)]"
                } ?? error.localizedDescription
                try? await self?.deliverHTTP(id, kind: "error", json: (try? jsonString(message)) ?? "\"Network error\"")
            }
            self?.queue.async { [weak self] in self?.requests.removeValue(forKey: id) }
        }
    }

    private func deliverHTTP(_ id: Int, kind: String, json: String, task: URLSessionDataTask? = nil) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async { [self] in
                guard !closed, requests[id] != nil else { continuation.resume(throwing: CancellationError()); return }
                credits[id] = continuation
                do {
                    let canContinue = try invoke("receiveHTTP", [id, kind, json])?.toBool() ?? true
                    if canContinue { credits.removeValue(forKey: id)?.resume() }
                    else if credits[id] != nil, let task {
                        task.suspend()
                        suspended[id] = task
                    }
                } catch {
                    credits.removeValue(forKey: id)?.resume(throwing: error)
                    shutdown(error)
                }
            }
        }
    }

    private func cancelHTTP(_ id: Int) {
        requests.removeValue(forKey: id)?.cancel()
        suspended.removeValue(forKey: id)?.cancel()
        credits.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }

    func close() {
        queue.async { [self] in
            guard !closed else { return }
            // dispose() drains JS microtasks, which may call nativeFinish synchronously.
            // Detach first so closing, not that late callback, owns the run's terminal result.
            let continuation = currentRun?.continuation
            currentRun = nil
            notify("dispose", [])
            let error = PiRuntimeError(.closing, "Runtime closed")
            shutdown(error)
            continuation?.resume(throwing: error)
        }
    }

    private func shutdown(_ error: any Error) {
        guard !closed else { return }
        closed = true
        for task in calls.values { task.cancel() }
        for task in requests.values { task.cancel() }
        for task in suspended.values { task.cancel() }
        for credit in credits.values { credit.resume(throwing: error) }
        for timer in timers.values { timer.cancel() }
        calls.removeAll(); requests.removeAll(); suspended.removeAll(); credits.removeAll(); timers.removeAll(); cancelledRuns.removeAll()
        currentRun?.continuation.resume(throwing: error)
        currentRun = nil
        session.invalidateAndCancel()
        runtime = nil
        context = nil
    }
}
