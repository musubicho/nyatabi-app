import CQuickJS
import Foundation

// repl sessions: one QuickJS context per session (a turn), kept across runs so top-level declarations persist. Each run
// gets its own thread; a host call blocks that thread until the harness answers it.
final class CodeSessions: @unchecked Sendable {
    struct Limits: Decodable, Sendable {
        let cpuMs: Double
        let hostCalls: Int
        let memoryBytes: Int
    }

    struct Outcome: Encodable, Sendable {
        let status: String
        let output: String
    }

    private final class Session: @unchecked Sendable {
        let pointer: OpaquePointer
        let cancelled = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        var busy = false
        var closed = false
        init(pointer: OpaquePointer) {
            self.pointer = pointer
            cancelled.initialize(to: 0)
        }
        func free() {
            qjs_session_free(pointer)
            cancelled.deallocate()
        }
    }

    private final class HostBox: @unchecked Sendable {
        let host: @Sendable (String, String) -> String
        init(host: @escaping @Sendable (String, String) -> String) { self.host = host }
    }

    private let lock = NSLock()
    private var sessions: [String: Session] = [:]

    func run(session id: String, setup: String, source: String, limits: Limits, host: @escaping @Sendable (String, String) -> String,
             onCancel: @escaping @Sendable () -> Void) async -> Outcome {
        let session: Session? = lock.withLock {
            if let existing = sessions[id] { return existing.busy ? nil : existing }
            guard let pointer = qjs_session_new(limits.memoryBytes) else { return nil }
            let created = Session(pointer: pointer)
            sessions[id] = created
            return created
        }
        guard let session else { return Outcome(status: "error", output: "Another script is still running.") }
        lock.withLock {
            session.busy = true
            session.cancelled.pointee = 0
        }
        let box = HostBox(host: host)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let thread = Thread { [self] in
                    let callback: qjs_host_fn = { opaque, name, arguments in
                        guard let opaque, let name, let arguments else { return nil }
                        let box = Unmanaged<HostBox>.fromOpaque(opaque).takeUnretainedValue()
                        return strdup(box.host(String(cString: name), String(cString: arguments)))
                    }
                    var result = setup.withCString { setup in
                        source.withCString { source in
                            qjs_session_run(session.pointer, setup, source, limits.cpuMs, limits.hostCalls, session.cancelled, callback,
                                            Unmanaged.passUnretained(box).toOpaque())
                        }
                    }
                    let status = switch result.status {
                    case 0: "ok"
                    case 2: "timeout"
                    default: "error"
                    }
                    let outcome = Outcome(status: status, output: result.output.map { String(cString: $0) } ?? "")
                    qjs_result_free(&result)
                    let closed = lock.withLock {
                        session.busy = false
                        return session.closed
                    }
                    if closed { session.free() }
                    continuation.resume(returning: outcome)
                }
                thread.stackSize = 4 << 20
                thread.start()
            }
        } onCancel: {
            session.cancelled.pointee = 1
            onCancel()
        }
    }

    // Stops a running script and frees the context once it returns.
    func close(_ id: String) {
        let idle: Session? = lock.withLock {
            guard let session = sessions.removeValue(forKey: id) else { return nil }
            session.closed = true
            session.cancelled.pointee = 1
            return session.busy ? nil : session
        }
        idle?.free()
    }

    func closeAll() {
        for id in lock.withLock({ Array(sessions.keys) }) { close(id) }
    }
}

// Host calls waiting for the harness, keyed by call id.
final class CodeReplies: @unchecked Sendable {
    final class Waiter: @unchecked Sendable {
        fileprivate let semaphore = DispatchSemaphore(value: 0)
        fileprivate var reply = #"{"error":"The call was cancelled."}"#

        func wait() -> String {
            semaphore.wait(timeout: .now() + 120) == .timedOut ? #"{"error":"The call did not finish in time."}"# : reply
        }
    }

    private let lock = NSLock()
    private var next = 0
    private var waiting: [Int: Waiter] = [:]

    func open() -> (Int, Waiter) {
        lock.withLock {
            next += 1
            let waiter = Waiter()
            waiting[next] = waiter
            return (next, waiter)
        }
    }

    func resolve(_ id: Int, reply: String) {
        guard let waiter = lock.withLock({ waiting.removeValue(forKey: id) }) else { return }
        waiter.reply = reply
        waiter.semaphore.signal()
    }

    func cancelAll() {
        let all = lock.withLock {
            defer { waiting.removeAll() }
            return Array(waiting.values)
        }
        all.forEach { $0.semaphore.signal() }
    }
}
